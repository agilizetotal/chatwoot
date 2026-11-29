<script setup>
// Follow-up agenda (agilizetotal fork): every open conversation with a
// scheduled follow-up the agent can see, grouped as overdue / today /
// tomorrow / next 7 days / later. Uses the board's inbox and agent filters.
import { computed, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import KanbanFollowUpsApi from 'dashboard/api/kanbanFollowUps';

import Avatar from 'dashboard/components-next/avatar/Avatar.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import {
  AGENDA_GROUPS,
  UNASSIGNED,
  dealValue,
  formatMoney,
  groupFollowUps,
  relativeTime,
} from './kanbanHelpers';

const props = defineProps({
  inboxId: { type: [String, Number], default: '' },
  assigneeId: { type: [String, Number], default: '' },
  boardTitles: { type: Array, default: () => [] },
  labelColors: { type: Object, default: () => ({}) },
  now: { type: Number, default: () => Date.now() },
  // Bumped by the board when conversations change, to reload the list.
  refreshKey: { type: Number, default: 0 },
});

const emit = defineEmits(['close', 'open']);

const { t, locale } = useI18n();
const items = ref([]);
const loading = ref(false);

const load = async () => {
  loading.value = true;
  try {
    const params = {};
    if (props.inboxId) params.inbox_id = props.inboxId;
    if (props.assigneeId && props.assigneeId !== UNASSIGNED) {
      params.assignee_id = props.assigneeId;
    }
    const { data } = await KanbanFollowUpsApi.list(params);
    let list = data?.payload || [];
    if (props.assigneeId === UNASSIGNED) list = list.filter(i => !i.assignee);
    items.value = list;
  } catch (error) {
    useAlert(t('KANBAN.BOARD.AGENDA_ERROR'));
  } finally {
    loading.value = false;
  }
};

const groups = computed(() => groupFollowUps(items.value, props.now));
const nonEmptyGroups = computed(() =>
  AGENDA_GROUPS.filter(name => groups.value[name].length)
);

const lang = computed(() => locale.value.replace('_', '-'));
const stageOfItem = item =>
  props.boardTitles.find(title => item.labels?.includes(title));
const valueOf = item =>
  dealValue({ custom_attributes: { valor: item.valor } });

onMounted(load);
watch(
  () => [props.inboxId, props.assigneeId, props.refreshKey],
  () => load()
);
</script>

<template>
  <aside
    class="absolute inset-y-0 right-0 z-20 flex flex-col w-full border-l shadow-xl sm:w-96 bg-n-solid-1 border-n-weak"
  >
    <div class="flex items-center gap-2 px-4 py-3 border-b border-n-weak">
      <Icon icon="i-lucide-calendar-clock" class="size-4 text-n-slate-11" />
      <h2 class="mb-0 text-sm font-medium text-n-slate-12">
        {{ t('KANBAN.BOARD.AGENDA_TITLE') }}
      </h2>
      <span class="px-1.5 text-xs rounded bg-n-alpha-2 text-n-slate-11">
        {{ items.length }}
      </span>
      <Button
        class="ml-auto"
        icon="i-lucide-x"
        slate
        ghost
        xs
        :title="t('KANBAN.BOARD.CLOSE')"
        @click="emit('close')"
      />
    </div>
    <div class="flex-1 min-h-0 px-3 py-2 overflow-y-auto">
      <p
        v-if="!loading && !nonEmptyGroups.length"
        class="py-8 text-sm text-center text-n-slate-10"
      >
        {{ t('KANBAN.BOARD.AGENDA_EMPTY') }}
      </p>
      <section v-for="name in nonEmptyGroups" :key="name" class="mb-3">
        <h3
          class="px-1 mb-1 text-xs font-medium tracking-wide uppercase"
          :class="name === 'overdue' ? 'text-n-ruby-11' : 'text-n-slate-10'"
        >
          {{ t(`KANBAN.BOARD.AGENDA_GROUP_${name.toUpperCase()}`) }}
          · {{ groups[name].length }}
        </h3>
        <button
          v-for="item in groups[name]"
          :key="item.id"
          type="button"
          class="flex items-center w-full gap-2 px-2 py-2 text-left rounded-lg hover:bg-n-alpha-2"
          @click="emit('open', item)"
        >
          <Avatar
            :name="item.contact?.name || ''"
            :src="item.contact?.thumbnail || ''"
            :size="28"
            rounded-full
          />
          <span class="flex flex-col flex-1 min-w-0">
            <span class="text-sm truncate text-n-slate-12">
              {{ item.contact?.name || `#${item.id}` }}
            </span>
            <span
              class="flex items-center gap-1.5 text-xs truncate text-n-slate-10"
            >
              <span
                v-if="stageOfItem(item)"
                class="flex items-center gap-1 truncate"
              >
                <span
                  class="rounded-full size-1.5"
                  :style="{ backgroundColor: labelColors[stageOfItem(item)] }"
                />
                {{ stageOfItem(item) }}
              </span>
              <span v-if="item.assignee?.name" class="truncate">
                · {{ item.assignee.name }}
              </span>
              <span v-if="valueOf(item) !== null" class="text-n-teal-11">
                · {{ formatMoney(valueOf(item)) }}
              </span>
            </span>
          </span>
          <span
            class="text-xs whitespace-nowrap"
            :class="name === 'overdue' ? 'text-n-ruby-11' : 'text-n-slate-11'"
            :title="item.date.toLocaleString(lang)"
          >
            {{
              name === 'today' || name === 'tomorrow'
                ? item.date.toLocaleTimeString(lang, {
                    hour: '2-digit',
                    minute: '2-digit',
                  })
                : relativeTime(item.date, now, lang)
            }}
          </span>
        </button>
      </section>
    </div>
  </aside>
</template>
