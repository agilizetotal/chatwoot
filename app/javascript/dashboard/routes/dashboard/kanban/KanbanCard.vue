<script setup>
import { computed, nextTick, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { dynamicTime } from 'shared/helpers/timeHelper';

import Avatar from 'dashboard/components-next/avatar/Avatar.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import CardPriorityIcon from 'dashboard/components-next/Conversation/ConversationCard/CardPriorityIcon.vue';
import {
  dealValue,
  daysSince,
  followUpOf,
  followUpState,
  formatMoney,
  parseMoneyInput,
  relativeTime,
  stageSince,
  toDateTimeLocal,
} from './kanbanHelpers';

const props = defineProps({
  conversation: { type: Object, required: true },
  boardTitles: { type: Array, default: () => [] },
  labelColors: { type: Object, default: () => ({}) },
  inboxName: { type: String, default: '' },
  isDragging: { type: Boolean, default: false },
  // Ticks from the board so every countdown updates together.
  now: { type: Number, default: () => Date.now() },
  // Column the card sits in and the account's "alert after N days" for it.
  stage: { type: String, default: '' },
  stageLimit: { type: Number, default: 0 },
});

const emit = defineEmits(['saveValue', 'saveFollowUp']);

const { t, locale } = useI18n();

// --- Follow-up ---------------------------------------------------------------
const editingFollowUp = ref(false);
const followUpDraft = ref('');
const followUpInput = ref(null);

const followUp = computed(() => followUpOf(props.conversation));
const followUpStatus = computed(() => followUpState(followUp.value, props.now));

const followUpText = computed(() =>
  followUp.value
    ? relativeTime(followUp.value, props.now, locale.value.replace('_', '-'))
    : t('KANBAN.BOARD.SCHEDULE_FOLLOW_UP')
);

const followUpTitle = computed(() =>
  followUp.value
    ? followUp.value.toLocaleString(locale.value.replace('_', '-'))
    : t('KANBAN.BOARD.SCHEDULE_FOLLOW_UP')
);

const followUpClass = computed(() => {
  if (followUpStatus.value === 'overdue') return 'text-n-ruby-11 font-medium';
  if (followUpStatus.value === 'soon') return 'text-n-amber-11 font-medium';
  if (followUpStatus.value === 'later') return 'text-n-slate-11';
  return 'text-n-slate-10';
});

const startFollowUp = async () => {
  const base = followUp.value || new Date(Date.now() + 24 * 60 * 60 * 1000);
  followUpDraft.value = toDateTimeLocal(base);
  editingFollowUp.value = true;
  await nextTick();
  followUpInput.value?.focus();
};

const commitFollowUp = () => {
  if (!editingFollowUp.value) return;
  editingFollowUp.value = false;
  if (!followUpDraft.value) return;
  const date = new Date(followUpDraft.value);
  if (Number.isNaN(date.getTime())) return;
  if (followUp.value && date.getTime() === followUp.value.getTime()) return;
  emit('saveFollowUp', date.toISOString());
};

// --- Time in stage -----------------------------------------------------------
const since = computed(() => stageSince(props.conversation, props.stage));
const stale = computed(
  () =>
    !!since.value &&
    props.stageLimit > 0 &&
    daysSince(since.value, props.now) >= props.stageLimit
);
const sinceText = computed(() =>
  since.value
    ? relativeTime(since.value, props.now, locale.value.replace('_', '-'))
    : ''
);
const sinceTitle = computed(() => {
  if (!since.value) return '';
  const date = since.value.toLocaleString(locale.value.replace('_', '-'));
  const base = t('KANBAN.BOARD.IN_STAGE_SINCE', { date });
  return stale.value
    ? `${base} · ${t('KANBAN.BOARD.STALE_HINT', { days: props.stageLimit })}`
    : base;
});

const editing = ref(false);
const draft = ref('');
const input = ref(null);

const sender = computed(() => props.conversation.meta?.sender || {});
const assignee = computed(() => props.conversation.meta?.assignee);
const value = computed(() => dealValue(props.conversation));
const unread = computed(() => props.conversation.unread_count || 0);

const lastMessage = computed(() => {
  const message =
    props.conversation.last_non_activity_message ||
    props.conversation.messages?.[0];
  return message?.content || '';
});

// Labels other than the board's own stage labels, shown as small chips.
const extraLabels = computed(() =>
  (props.conversation.labels || []).filter(
    label => !props.boardTitles.includes(label)
  )
);

const startEdit = async () => {
  draft.value = value.value === null ? '' : String(value.value);
  editing.value = true;
  await nextTick();
  input.value?.focus();
  input.value?.select();
};

const commit = () => {
  if (!editing.value) return;
  editing.value = false;
  const parsed = parseMoneyInput(draft.value);
  if (parsed === value.value) return;
  emit('saveValue', parsed);
};

const cancel = () => {
  editing.value = false;
};
</script>

<template>
  <article
    class="p-3 border rounded-lg select-none bg-n-solid-1 hover:border-n-strong touch-manipulation"
    :class="[
      isDragging ? 'opacity-40' : 'cursor-grab',
      followUpStatus === 'overdue' || stale
        ? 'border-n-ruby-9'
        : 'border-n-weak',
    ]"
  >
    <div class="flex items-center gap-2">
      <Avatar
        :name="sender.name || ''"
        :src="sender.thumbnail || ''"
        :size="24"
        rounded-full
      />
      <span class="text-sm font-medium truncate text-n-slate-12">
        {{ sender.name || `#${conversation.id}` }}
      </span>
      <CardPriorityIcon
        v-if="conversation.priority"
        :priority="conversation.priority"
        class="flex-shrink-0"
      />
      <span class="ml-auto text-xs whitespace-nowrap text-n-slate-10">
        {{ dynamicTime(conversation.timestamp) }}
      </span>
    </div>

    <p
      v-if="lastMessage"
      class="mt-2 mb-0 text-xs break-words text-n-slate-11 line-clamp-2"
    >
      {{ lastMessage }}
    </p>

    <div v-if="extraLabels.length" class="flex flex-wrap gap-1 mt-2">
      <span
        v-for="label in extraLabels"
        :key="label"
        class="flex items-center gap-1 px-1.5 py-0.5 text-[11px] rounded bg-n-alpha-2 text-n-slate-11"
      >
        <span
          class="rounded-full size-1.5"
          :style="{ backgroundColor: labelColors[label] }"
        />
        {{ label }}
      </span>
    </div>

    <div class="flex items-center gap-2 mt-2 text-xs text-n-slate-10">
      <span>{{ `#${conversation.id}` }}</span>
      <span v-if="inboxName" class="truncate max-w-24">{{ inboxName }}</span>
      <span
        v-if="since"
        class="flex items-center gap-1 whitespace-nowrap"
        :class="stale ? 'text-n-ruby-11 font-medium' : ''"
        :title="sinceTitle"
      >
        <Icon icon="i-lucide-hourglass" class="size-3" />
        {{ sinceText }}
      </span>
      <span v-if="assignee?.name" class="flex items-center gap-1 truncate">
        <Icon icon="i-lucide-user" class="size-3" />
        {{ assignee.name }}
      </span>
      <span
        v-if="unread"
        class="px-1.5 ml-auto rounded-full bg-n-brand text-white text-[11px]"
        :title="t('KANBAN.BOARD.UNREAD')"
      >
        {{ unread }}
      </span>
    </div>

    <div
      class="flex flex-wrap items-center gap-1 mt-2"
      data-kanban-no-drag
      @click.stop
      @pointerdown.stop
    >
      <input
        v-if="editingFollowUp"
        ref="followUpInput"
        v-model="followUpDraft"
        type="datetime-local"
        class="!w-full !h-7 !px-2 !py-0 !mb-0 text-xs border rounded-md bg-n-solid-2 border-n-brand text-n-slate-12"
        @keydown.enter.prevent="commitFollowUp"
        @keydown.esc.prevent="editingFollowUp = false"
        @blur="commitFollowUp"
      />
      <template v-else-if="!editing">
        <button
          type="button"
          class="flex items-center gap-1 px-1.5 py-0.5 text-xs rounded-md hover:bg-n-alpha-2"
          :class="followUpClass"
          :title="followUpTitle"
          @click="startFollowUp"
        >
          <Icon
            :icon="
              followUpStatus === 'overdue'
                ? 'i-lucide-alarm-clock-off'
                : 'i-lucide-alarm-clock'
            "
            class="size-3.5"
          />
          {{ followUpText }}
        </button>
        <button
          v-if="followUp"
          type="button"
          class="p-0.5 rounded hover:bg-n-alpha-2 text-n-slate-10"
          :title="t('KANBAN.BOARD.CLEAR_FOLLOW_UP')"
          @click="emit('saveFollowUp', null)"
        >
          <Icon icon="i-lucide-x" class="size-3" />
        </button>
      </template>
    </div>

    <div
      v-if="!editingFollowUp"
      class="mt-1"
      data-kanban-no-drag
      @click.stop
      @pointerdown.stop
    >
      <input
        v-if="editing"
        ref="input"
        v-model="draft"
        inputmode="decimal"
        class="w-full h-7 px-2 mb-0 text-xs border rounded-md bg-n-solid-2 border-n-brand text-n-slate-12"
        :placeholder="t('KANBAN.BOARD.VALUE_PLACEHOLDER')"
        @keydown.enter.prevent="commit"
        @keydown.esc.prevent="cancel"
        @blur="commit"
      />
      <button
        v-else
        type="button"
        class="flex items-center gap-1 px-1.5 py-0.5 text-xs rounded-md hover:bg-n-alpha-2"
        :class="value !== null ? 'text-n-teal-11 font-medium' : 'text-n-slate-10'"
        :title="t('KANBAN.BOARD.EDIT_VALUE')"
        @click="startEdit"
      >
        <Icon icon="i-lucide-circle-dollar-sign" class="size-3.5" />
        {{ value !== null ? formatMoney(value) : t('KANBAN.BOARD.ADD_VALUE') }}
      </button>
    </div>
  </article>
</template>
