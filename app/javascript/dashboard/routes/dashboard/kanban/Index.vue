<script setup>
// Kanban board (agilizetotal fork). Each column is one account label; a
// conversation sits in the first board column whose label it carries.
// Dragging a card swaps the board label for the target column's label and
// keeps every other label. Columns are saved per user and account in UI
// settings, so they follow the agent across devices.
import { computed, onMounted, reactive, ref, watch } from 'vue';
import { useRouter } from 'vue-router';
import { useI18n } from 'vue-i18n';
import { useStore, useMapGetter } from 'dashboard/composables/store.js';
import { useUISettings } from 'dashboard/composables/useUISettings';
import { useAlert } from 'dashboard/composables';
import ConversationApi from 'dashboard/api/inbox/conversation';
import ConversationLabelsApi from 'dashboard/api/conversations';
import { dynamicTime } from 'shared/helpers/timeHelper';

import Icon from 'dashboard/components-next/icon/Icon.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import Avatar from 'dashboard/components-next/avatar/Avatar.vue';

const NO_STAGE = '__no_stage__';
const PAGE_SIZE = 25;

const { t } = useI18n();
const store = useStore();
const router = useRouter();
const { uiSettings, updateUISettings } = useUISettings();

const allLabels = useMapGetter('labels/getLabels');
const accountId = useMapGetter('getCurrentAccountId');

const settingsKey = computed(() => `kanban_columns_${accountId.value}`);
const status = ref('open');
const showConfig = ref(false);
const draggingId = ref(null);
const dropTarget = ref(null);

// column key -> { items, page, hasMore, loading }
const columns = reactive({});

const columnTitles = computed(() => {
  const saved = uiSettings.value?.[settingsKey.value];
  const existing = new Set(allLabels.value.map(l => l.title));
  return Array.isArray(saved) ? saved.filter(title => existing.has(title)) : [];
});

const labelByTitle = computed(() =>
  Object.fromEntries(allLabels.value.map(l => [l.title, l]))
);

const boardKeys = computed(() => [NO_STAGE, ...columnTitles.value]);

const columnState = key => {
  if (!columns[key]) {
    columns[key] = { items: [], page: 0, hasMore: true, loading: false };
  }
  return columns[key];
};

const stageOf = conversation =>
  columnTitles.value.find(title => conversation.labels?.includes(title)) ||
  NO_STAGE;

const fetchPage = async key => {
  const col = columnState(key);
  if (col.loading || !col.hasMore) return;
  col.loading = true;
  try {
    const page = col.page + 1;
    const { data } = await ConversationApi.get({
      status: status.value,
      assigneeType: 'all',
      page,
      labels: key === NO_STAGE ? undefined : [key],
      sortBy: 'last_activity_at_desc',
    });
    const payload = data?.data?.payload || [];
    // The unlabelled column has no server filter: it shows the recent
    // conversations that carry none of the board's labels. A labelled column
    // keeps only the cards whose first board label is its own, so a
    // conversation with two board labels shows up once.
    const items = payload.filter(c => stageOf(c) === key);
    const seen = new Set(col.items.map(c => c.id));
    col.items.push(...items.filter(c => !seen.has(c.id)));
    col.page = page;
    col.hasMore = payload.length >= PAGE_SIZE;
  } catch (error) {
    useAlert(t('KANBAN.BOARD.LOAD_ERROR'));
  } finally {
    col.loading = false;
  }
};

const reload = () => {
  Object.keys(columns).forEach(key => delete columns[key]);
  boardKeys.value.forEach(key => fetchPage(key));
};

const saveColumns = titles => {
  updateUISettings({ [settingsKey.value]: titles });
};

const toggleColumn = title => {
  const current = [...columnTitles.value];
  const index = current.indexOf(title);
  if (index >= 0) current.splice(index, 1);
  else current.push(title);
  saveColumns(current);
};

const moveColumn = (title, delta) => {
  const current = [...columnTitles.value];
  const index = current.indexOf(title);
  const target = index + delta;
  if (index < 0 || target < 0 || target >= current.length) return;
  [current[index], current[target]] = [current[target], current[index]];
  saveColumns(current);
};

const onDragStart = (event, conversation, fromKey) => {
  draggingId.value = conversation.id;
  event.dataTransfer.effectAllowed = 'move';
  event.dataTransfer.setData(
    'text/plain',
    JSON.stringify({ id: conversation.id, from: fromKey })
  );
};

const onDragEnd = () => {
  draggingId.value = null;
  dropTarget.value = null;
};

const onDrop = async (event, toKey) => {
  dropTarget.value = null;
  let info;
  try {
    info = JSON.parse(event.dataTransfer.getData('text/plain'));
  } catch {
    return;
  }
  const { id, from } = info || {};
  if (!id || from === toKey) return;

  const source = columnState(from);
  const target = columnState(toKey);
  const index = source.items.findIndex(c => c.id === id);
  if (index < 0) return;
  const conversation = source.items[index];

  const boardLabels = new Set(columnTitles.value);
  const kept = (conversation.labels || []).filter(l => !boardLabels.has(l));
  const nextLabels = toKey === NO_STAGE ? kept : [...kept, toKey];
  const previousLabels = conversation.labels;

  // Move optimistically, roll back if the server refuses.
  source.items.splice(index, 1);
  conversation.labels = nextLabels;
  target.items.unshift(conversation);
  try {
    await ConversationLabelsApi.updateLabels(id, nextLabels);
  } catch (error) {
    target.items.splice(target.items.indexOf(conversation), 1);
    conversation.labels = previousLabels;
    source.items.splice(index, 0, conversation);
    useAlert(t('KANBAN.BOARD.MOVE_ERROR'));
  }
};

const openConversation = conversation => {
  router.push({
    name: 'inbox_conversation',
    params: { conversation_id: conversation.id },
  });
};

const lastMessage = conversation => {
  const message =
    conversation.last_non_activity_message || conversation.messages?.[0];
  return message?.content || '';
};

const columnName = key => (key === NO_STAGE ? t('KANBAN.BOARD.NO_STAGE') : key);

const columnColor = key =>
  key === NO_STAGE ? '#8b8d98' : labelByTitle.value[key]?.color;

onMounted(async () => {
  await store.dispatch('labels/get');
  reload();
});

watch(status, reload);
watch(columnTitles, (next, prev) => {
  if (JSON.stringify(next) !== JSON.stringify(prev)) reload();
});
</script>

<template>
  <section class="flex flex-col w-full h-full overflow-hidden bg-n-surface-1">
    <header
      class="flex flex-wrap items-center justify-between gap-3 px-6 py-4 border-b border-n-weak"
    >
      <div class="flex items-center gap-2">
        <Icon icon="i-lucide-columns-3" class="size-5 text-n-slate-11" />
        <h1 class="mb-0 text-lg font-medium text-n-slate-12">
          {{ t('KANBAN.BOARD.TITLE') }}
        </h1>
      </div>
      <div class="flex items-center gap-2">
        <select
          v-model="status"
          class="h-8 px-2 mb-0 text-sm border rounded-lg bg-n-solid-1 border-n-weak text-n-slate-12"
        >
          <option value="open">{{ t('KANBAN.BOARD.STATUS_OPEN') }}</option>
          <option value="pending">
            {{ t('KANBAN.BOARD.STATUS_PENDING') }}
          </option>
          <option value="resolved">
            {{ t('KANBAN.BOARD.STATUS_RESOLVED') }}
          </option>
          <option value="all">{{ t('KANBAN.BOARD.STATUS_ALL') }}</option>
        </select>
        <Button
          icon="i-lucide-refresh-cw"
          slate
          faded
          sm
          :label="t('KANBAN.BOARD.REFRESH')"
          @click="reload"
        />
        <Button
          icon="i-lucide-settings-2"
          blue
          sm
          :label="t('KANBAN.BOARD.CONFIGURE')"
          @click="showConfig = !showConfig"
        />
      </div>
    </header>

    <div
      v-if="showConfig"
      class="px-6 py-4 border-b border-n-weak bg-n-solid-1"
    >
      <p class="mb-3 text-sm text-n-slate-11">
        {{ t('KANBAN.BOARD.CONFIGURE_HELP') }}
      </p>
      <p v-if="!allLabels.length" class="text-sm text-n-slate-11">
        {{ t('KANBAN.BOARD.NO_LABELS') }}
      </p>
      <div class="flex flex-wrap gap-2">
        <button
          v-for="label in allLabels"
          :key="label.id"
          type="button"
          class="flex items-center gap-2 px-3 py-1.5 text-sm border rounded-lg"
          :class="
            columnTitles.includes(label.title)
              ? 'border-n-brand bg-n-alpha-2 text-n-slate-12'
              : 'border-n-weak text-n-slate-11'
          "
          @click="toggleColumn(label.title)"
        >
          <span
            class="rounded-full size-2.5"
            :style="{ backgroundColor: label.color }"
          />
          {{ label.title }}
          <Icon
            v-if="columnTitles.includes(label.title)"
            icon="i-lucide-check"
            class="size-3.5"
          />
        </button>
      </div>
      <div v-if="columnTitles.length" class="flex flex-wrap gap-2 mt-4">
        <span class="self-center text-xs text-n-slate-10">
          {{ t('KANBAN.BOARD.ORDER') }}
        </span>
        <span
          v-for="(title, index) in columnTitles"
          :key="title"
          class="flex items-center gap-1 px-2 py-1 text-xs rounded-md bg-n-alpha-2 text-n-slate-12"
        >
          <button
            type="button"
            :disabled="index === 0"
            class="disabled:opacity-30"
            @click="moveColumn(title, -1)"
          >
            <Icon icon="i-lucide-chevron-left" class="size-3.5" />
          </button>
          {{ title }}
          <button
            type="button"
            :disabled="index === columnTitles.length - 1"
            class="disabled:opacity-30"
            @click="moveColumn(title, 1)"
          >
            <Icon icon="i-lucide-chevron-right" class="size-3.5" />
          </button>
        </span>
      </div>
    </div>

    <div
      v-if="!columnTitles.length && !showConfig"
      class="px-6 py-3 text-sm text-n-slate-11"
    >
      {{ t('KANBAN.BOARD.EMPTY_BOARD') }}
    </div>

    <div class="flex flex-1 min-h-0 gap-4 p-4 overflow-x-auto">
      <div
        v-for="key in boardKeys"
        :key="key"
        class="flex flex-col flex-shrink-0 h-full border w-72 rounded-xl bg-n-solid-2 transition-colors"
        :class="dropTarget === key ? 'border-n-brand' : 'border-n-weak'"
        @dragover.prevent="dropTarget = key"
        @drop.prevent="onDrop($event, key)"
      >
        <div class="flex items-center gap-2 px-3 py-3">
          <span
            class="flex-shrink-0 rounded-full size-2.5"
            :style="{ backgroundColor: columnColor(key) }"
          />
          <span class="text-sm font-medium truncate text-n-slate-12">
            {{ columnName(key) }}
          </span>
          <span
            class="px-1.5 ml-auto text-xs rounded bg-n-alpha-2 text-n-slate-11"
          >
            {{ columnState(key).items.length
            }}{{ columnState(key).hasMore ? '+' : '' }}
          </span>
        </div>

        <div
          class="flex flex-col flex-1 min-h-0 gap-2 px-2 pb-2 overflow-y-auto"
        >
          <article
            v-for="conversation in columnState(key).items"
            :key="conversation.id"
            draggable="true"
            class="p-3 border rounded-lg cursor-grab bg-n-solid-1 border-n-weak hover:border-n-strong"
            :class="{ 'opacity-40': draggingId === conversation.id }"
            @dragstart="onDragStart($event, conversation, key)"
            @dragend="onDragEnd"
            @click="openConversation(conversation)"
          >
            <div class="flex items-center gap-2">
              <Avatar
                :name="conversation.meta?.sender?.name || ''"
                :src="conversation.meta?.sender?.thumbnail || ''"
                :size="24"
                rounded-full
              />
              <span class="text-sm font-medium truncate text-n-slate-12">
                {{ conversation.meta?.sender?.name || '#' + conversation.id }}
              </span>
              <span class="ml-auto text-xs whitespace-nowrap text-n-slate-10">
                {{ dynamicTime(conversation.timestamp) }}
              </span>
            </div>
            <p
              v-if="lastMessage(conversation)"
              class="mt-2 mb-0 text-xs text-n-slate-11 line-clamp-2"
            >
              {{ lastMessage(conversation) }}
            </p>
            <div class="flex items-center gap-2 mt-2 text-xs text-n-slate-10">
              <span>#{{ conversation.id }}</span>
              <span v-if="conversation.meta?.assignee?.name" class="truncate">
                · {{ conversation.meta.assignee.name }}
              </span>
            </div>
          </article>

          <p
            v-if="!columnState(key).loading && !columnState(key).items.length"
            class="py-6 text-xs text-center text-n-slate-10"
          >
            {{ t('KANBAN.BOARD.EMPTY_COLUMN') }}
          </p>
          <Button
            v-if="columnState(key).hasMore || columnState(key).loading"
            slate
            ghost
            xs
            :is-loading="columnState(key).loading"
            :label="t('KANBAN.BOARD.LOAD_MORE')"
            @click="fetchPage(key)"
          />
        </div>
      </div>
    </div>
  </section>
</template>
