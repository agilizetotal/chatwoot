<script setup>
// Kanban board (agilizetotal fork). Each column is one account label; a
// conversation sits in the first board column whose label it carries.
// Dragging a card swaps the board label for the target column's label and
// keeps every other label. Columns are saved per user and account in UI
// settings, so they follow the agent across devices.
//
// Columns load through the conversation filter API so the server applies the
// status / inbox / agent filters and returns each column's real total. The
// board refreshes itself when a conversation changes (websocket events) and
// once a minute as a fallback.
import {
  computed,
  onBeforeUnmount,
  onMounted,
  reactive,
  ref,
  watch,
} from 'vue';
import { useRouter } from 'vue-router';
import { useI18n } from 'vue-i18n';
import { useStore, useMapGetter } from 'dashboard/composables/store.js';
import { useUISettings } from 'dashboard/composables/useUISettings';
import { useAlert } from 'dashboard/composables';
import { useAdmin } from 'dashboard/composables/useAdmin';
import KanbanSettingsApi from 'dashboard/api/kanbanSettings';
import { useEmitter } from 'dashboard/composables/emitter';
import ConversationApi from 'dashboard/api/inbox/conversation';
import ConversationLabelsApi from 'dashboard/api/conversations';

import Icon from 'dashboard/components-next/icon/Icon.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import MessageApi from 'dashboard/api/inbox/message';
import KanbanCard from './KanbanCard.vue';
import KanbanAgenda from './KanbanAgenda.vue';
import {
  NO_STAGE,
  UNASSIGNED,
  DEAL_VALUE_KEY,
  FOLLOW_UP_KEY,
  buildColumnFilter,
  followUpOf,
  followUpState,
  formatMoney,
  isStale,
  labelsAfterMove,
  matchesSearch,
  renderStageMessage,
  stageOf,
  sumDealValues,
  withStageEntered,
} from './kanbanHelpers';

const PAGE_SIZE = 25;
const DRAG_THRESHOLD = 6;
const TOUCH_HOLD_MS = 250;
const AUTO_REFRESH_MS = 60000;
const EVENT_REFRESH_DELAY_MS = 1500;

const { t } = useI18n();
const store = useStore();
const router = useRouter();
const { uiSettings, updateUISettings } = useUISettings();

const allLabels = useMapGetter('labels/getLabels');
const inboxes = useMapGetter('inboxes/getInboxes');
const agents = useMapGetter('agents/getAgents');
const accountId = useMapGetter('getCurrentAccountId');

const settingsKey = computed(() => `kanban_columns_${accountId.value}`);
const filtersKey = computed(() => `kanban_filters_${accountId.value}`);

const savedFilters = uiSettings.value?.[filtersKey.value] || {};
const status = ref(savedFilters.status || 'open');
const inboxId = ref(savedFilters.inboxId || '');
const assigneeId = ref(savedFilters.assigneeId || '');
const search = ref('');
const onlyOverdue = ref(false);
const onlyStale = ref(false);
const showConfig = ref(false);
const showAgenda = ref(false);
const agendaRefreshKey = ref(0);

// One clock for every follow-up countdown on the board.
const now = ref(Date.now());
let clockTimer = null;

// --- Board settings: shared by the whole account, edited by administrators.
// The first version kept columns and stage messages per user in UI settings;
// those are still used until an administrator saves the account's board.
const { isAdmin } = useAdmin();
const boardSettings = ref({
  columns: [],
  stage_messages: {},
  stage_limits: {},
});
let boardReady = false;

const hasAccountSettings = computed(
  () =>
    boardSettings.value.columns.length > 0 ||
    Object.keys(boardSettings.value.stage_messages || {}).length > 0 ||
    Object.keys(boardSettings.value.stage_limits || {}).length > 0
);

const legacyColumns = computed(() => {
  const saved = uiSettings.value?.[settingsKey.value];
  return Array.isArray(saved) ? saved : [];
});

// title -> { text, is_private }, the API's shape.
const legacyStageMessages = computed(() => {
  const saved =
    uiSettings.value?.[`kanban_stage_messages_${accountId.value}`] || {};
  return Object.fromEntries(
    Object.entries(saved).map(([title, config]) => [
      title,
      { text: config?.text || '', is_private: config?.isPrivate !== false },
    ])
  );
});

const rawColumns = computed(() =>
  hasAccountSettings.value
    ? boardSettings.value.columns
    : legacyColumns.value
);

const stageMessages = computed(() =>
  hasAccountSettings.value
    ? boardSettings.value.stage_messages
    : legacyStageMessages.value
);

// title -> days; only kept on the account board (no legacy per-user version).
const stageLimits = computed(() => boardSettings.value.stage_limits || {});

const saveBoardSettings = async changes => {
  if (!isAdmin.value) return;
  const previous = boardSettings.value;
  // Always send the whole board, so legacy per-user values move to the account.
  const next = {
    columns: rawColumns.value,
    stage_messages: stageMessages.value,
    stage_limits: stageLimits.value,
    ...changes,
  };
  boardSettings.value = next;
  try {
    const { data } = await KanbanSettingsApi.update(next);
    boardSettings.value = { stage_limits: {}, ...data };
  } catch (error) {
    boardSettings.value = previous;
    useAlert(t('KANBAN.BOARD.SETTINGS_ERROR'));
  }
};

const updateStageMessage = (title, changes) => {
  const current = stageMessages.value[title] || { text: '', is_private: true };
  saveBoardSettings({
    stage_messages: {
      ...stageMessages.value,
      [title]: { ...current, ...changes },
    },
  });
};

const updateStageLimit = (title, raw) => {
  const days = Number.parseInt(raw, 10);
  const next = { ...stageLimits.value };
  if (Number.isFinite(days) && days > 0) next[title] = days;
  else delete next[title];
  saveBoardSettings({ stage_limits: next });
};

// column key -> { items, page, total, hasMore, loading }
const columns = reactive({});
let loadGeneration = 0;

const columnTitles = computed(() => {
  const existing = new Set(allLabels.value.map(l => l.title));
  return rawColumns.value.filter(title => existing.has(title));
});

const labelColors = computed(() =>
  Object.fromEntries(allLabels.value.map(l => [l.title, l.color]))
);

const inboxNames = computed(() =>
  Object.fromEntries(inboxes.value.map(i => [i.id, i.name]))
);

const boardKeys = computed(() => [NO_STAGE, ...columnTitles.value]);

const emptyColumn = () => ({
  items: [],
  page: 0,
  total: null,
  hasMore: true,
  loading: false,
});

const columnState = key => {
  if (!columns[key]) columns[key] = emptyColumn();
  return columns[key];
};

const isOverdue = conversation =>
  followUpState(followUpOf(conversation), now.value) === 'overdue';

const isStaleIn = (conversation, key) =>
  isStale(conversation, key, stageLimits.value[key], now.value);

const visibleItems = key =>
  columnState(key).items.filter(
    c =>
      matchesSearch(c, search.value) &&
      (!onlyOverdue.value || isOverdue(c)) &&
      (!onlyStale.value || isStaleIn(c, key))
  );

const staleCount = computed(() =>
  boardKeys.value.reduce(
    (total, key) =>
      total + columnState(key).items.filter(c => isStaleIn(c, key)).length,
    0
  )
);

const overdueCount = computed(() =>
  boardKeys.value.reduce(
    (total, key) => total + columnState(key).items.filter(isOverdue).length,
    0
  )
);

const columnTotal = key => {
  const col = columnState(key);
  return col.total ?? col.items.length;
};

const columnValue = key => sumDealValues(visibleItems(key));

const boardValue = computed(() =>
  boardKeys.value.reduce((total, key) => total + columnValue(key), 0)
);

const requestPage = (key, page) =>
  ConversationApi.filter({
    queryData: {
      payload: buildColumnFilter({
        key,
        boardTitles: columnTitles.value,
        status: status.value,
        inboxId: inboxId.value,
        assigneeId: assigneeId.value,
      }),
    },
    page,
    sortBy: 'last_activity_at_desc',
  });

const fetchPage = async key => {
  const col = columnState(key);
  if (col.loading || !col.hasMore) return;
  const generation = loadGeneration;
  col.loading = true;
  try {
    const page = col.page + 1;
    const { data } = await requestPage(key, page);
    if (generation !== loadGeneration) return;
    const payload = data?.payload || [];
    // A conversation with two board labels is listed by both columns' queries;
    // only the column of its first board label keeps it.
    const items = payload.filter(c => stageOf(c, columnTitles.value) === key);
    const seen = new Set(col.items.map(c => c.id));
    col.items.push(...items.filter(c => !seen.has(c.id)));
    col.page = page;
    col.total = data?.meta?.all_count ?? null;
    col.hasMore = payload.length >= PAGE_SIZE;
  } catch (error) {
    if (generation === loadGeneration) useAlert(t('KANBAN.BOARD.LOAD_ERROR'));
  } finally {
    col.loading = false;
  }
};

const reload = () => {
  loadGeneration += 1;
  Object.keys(columns).forEach(key => delete columns[key]);
  boardKeys.value.forEach(key => fetchPage(key));
};

// --- Silent refresh: reload the pages already shown, without flicker. -------
const drag = reactive({
  active: false,
  conversation: null,
  from: null,
  over: null,
  x: 0,
  y: 0,
  offsetX: 0,
  offsetY: 0,
  width: 0,
});
let pendingMoves = 0;
let refreshTimer = null;
let intervalTimer = null;

const silentRefresh = async () => {
  if (drag.active || pendingMoves > 0 || document.hidden) return;
  const generation = loadGeneration;
  await Promise.all(
    boardKeys.value.map(async key => {
      const col = columnState(key);
      if (col.loading) return;
      const pages = Math.max(col.page, 1);
      try {
        const responses = await Promise.all(
          Array.from({ length: pages }, (_, i) => requestPage(key, i + 1))
        );
        if (generation !== loadGeneration || drag.active || pendingMoves > 0) {
          return;
        }
        const payload = responses.flatMap(r => r.data?.payload || []);
        const seen = new Set();
        col.items = payload.filter(c => {
          if (seen.has(c.id) || stageOf(c, columnTitles.value) !== key) {
            return false;
          }
          seen.add(c.id);
          return true;
        });
        const last = responses[responses.length - 1]?.data;
        col.total = last?.meta?.all_count ?? col.total;
        col.hasMore = (last?.payload || []).length >= PAGE_SIZE;
        col.page = pages;
      } catch {
        // A failed background refresh keeps the board as it is.
      }
    })
  );
};

const scheduleRefresh = () => {
  clearTimeout(refreshTimer);
  refreshTimer = setTimeout(() => {
    silentRefresh();
    if (showAgenda.value) agendaRefreshKey.value += 1;
  }, EVENT_REFRESH_DELAY_MS);
};

useEmitter('fetch_conversation_stats', scheduleRefresh);

// --- Column configuration ----------------------------------------------------
const saveColumns = titles => saveBoardSettings({ columns: titles });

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

// --- Moving cards ------------------------------------------------------------
const moveConversation = async (conversationId, fromKey, toKey) => {
  if (fromKey === toKey) return;
  const source = columnState(fromKey);
  const target = columnState(toKey);
  const index = source.items.findIndex(c => c.id === conversationId);
  if (index < 0) return;
  const conversation = source.items[index];
  const nextLabels = labelsAfterMove(conversation, columnTitles.value, toKey);
  const previousLabels = conversation.labels;
  const previousAttributes = conversation.additional_attributes;

  // Move optimistically, roll back if the server refuses.
  source.items.splice(index, 1);
  if (source.total !== null) source.total -= 1;
  conversation.labels = nextLabels;
  // The server records the real time too; this only shows "now" right away.
  if (toKey !== NO_STAGE) {
    conversation.additional_attributes = withStageEntered(conversation, toKey);
  }
  target.items.unshift(conversation);
  if (target.total !== null) target.total += 1;
  pendingMoves += 1;
  let moved = false;
  try {
    await ConversationLabelsApi.updateLabels(conversationId, nextLabels);
    moved = true;
  } catch (error) {
    target.items.splice(target.items.indexOf(conversation), 1);
    if (target.total !== null) target.total -= 1;
    conversation.labels = previousLabels;
    conversation.additional_attributes = previousAttributes;
    source.items.splice(index, 0, conversation);
    if (source.total !== null) source.total += 1;
    useAlert(t('KANBAN.BOARD.MOVE_ERROR'));
  } finally {
    pendingMoves -= 1;
  }
  if (!moved || toKey === NO_STAGE) return;

  // Stage message: a note or a reply sent when a card enters the column.
  const config = stageMessages.value[toKey];
  const content = renderStageMessage(config?.text, conversation, toKey);
  if (!content) return;
  try {
    await MessageApi.create({
      conversationId,
      message: content,
      private: config.is_private !== false,
    });
  } catch (error) {
    useAlert(t('KANBAN.BOARD.STAGE_MESSAGE_ERROR'));
  }
};

const ATTRIBUTE_ERRORS = {
  [DEAL_VALUE_KEY]: 'KANBAN.BOARD.VALUE_ERROR',
  [FOLLOW_UP_KEY]: 'KANBAN.BOARD.FOLLOW_UP_ERROR',
};

// The endpoint replaces every custom attribute, so the others are sent along.
const saveAttribute = async (conversation, key, value) => {
  const previous = conversation.custom_attributes || {};
  const next = { ...previous };
  if (value === null) delete next[key];
  else next[key] = value;
  conversation.custom_attributes = next;
  try {
    await ConversationApi.updateCustomAttributes({
      conversationId: conversation.id,
      customAttributes: next,
    });
  } catch (error) {
    conversation.custom_attributes = previous;
    useAlert(t(ATTRIBUTE_ERRORS[key]));
  }
};

const openConversation = conversation => {
  router.push({
    name: 'inbox_conversation',
    params: { conversation_id: conversation.id },
  });
};

// Pointer-based drag and drop: works with mouse, pen and touch (press and hold
// on touch screens, so a quick swipe still scrolls the board).
const board = ref(null);
let pointer = null;

const columnAt = (x, y) =>
  document
    .elementFromPoint(x, y)
    ?.closest('[data-kanban-column]')
    ?.getAttribute('data-kanban-column') ?? null;

const autoScroll = x => {
  const el = board.value;
  if (!el) return;
  const rect = el.getBoundingClientRect();
  if (x < rect.left + 60) el.scrollLeft -= 20;
  else if (x > rect.right - 60) el.scrollLeft += 20;
};

const beginDrag = () => {
  drag.active = true;
  drag.conversation = pointer.conversation;
  drag.from = pointer.from;
  drag.width = pointer.rect.width;
  drag.offsetX = pointer.startX - pointer.rect.left;
  drag.offsetY = pointer.startY - pointer.rect.top;
  drag.x = pointer.startX;
  drag.y = pointer.startY;
  drag.over = pointer.from;
};

const onPointerMove = event => {
  if (!pointer) return;
  if (!drag.active) {
    const dx = Math.abs(event.clientX - pointer.startX);
    const dy = Math.abs(event.clientY - pointer.startY);
    if (pointer.isTouch) {
      // Finger moved before the hold finished: it is a scroll, not a drag.
      if (dx > DRAG_THRESHOLD || dy > DRAG_THRESHOLD) cancelPointer();
      return;
    }
    if (dx < DRAG_THRESHOLD && dy < DRAG_THRESHOLD) return;
    beginDrag();
  }
  event.preventDefault();
  drag.x = event.clientX;
  drag.y = event.clientY;
  drag.over = columnAt(event.clientX, event.clientY);
  autoScroll(event.clientX);
};

function cleanupPointerListeners() {
  window.removeEventListener('pointermove', onPointerMove);
  // eslint-disable-next-line no-use-before-define
  window.removeEventListener('pointerup', onPointerUp);
  // eslint-disable-next-line no-use-before-define
  window.removeEventListener('pointercancel', cancelPointer);
}

function cancelPointer() {
  if (pointer?.holdTimer) clearTimeout(pointer.holdTimer);
  pointer = null;
  drag.active = false;
  drag.conversation = null;
  drag.over = null;
  cleanupPointerListeners();
}

function onPointerUp(event) {
  if (!pointer) return;
  const { conversation, from } = pointer;
  const wasDragging = drag.active;
  const over = wasDragging ? columnAt(event.clientX, event.clientY) : null;
  cancelPointer();
  if (!wasDragging) {
    openConversation(conversation);
    return;
  }
  if (over && over !== from) moveConversation(conversation.id, from, over);
}

const onCardPointerDown = (event, conversation, fromKey) => {
  if (event.button !== undefined && event.button !== 0) return;
  if (event.target.closest('[data-kanban-no-drag]')) return;
  const isTouch = event.pointerType === 'touch';
  pointer = {
    conversation,
    from: fromKey,
    startX: event.clientX,
    startY: event.clientY,
    rect: event.currentTarget.getBoundingClientRect(),
    isTouch,
    holdTimer: null,
  };
  if (isTouch) {
    pointer.holdTimer = setTimeout(() => {
      if (pointer) beginDrag();
    }, TOUCH_HOLD_MS);
  }
  window.addEventListener('pointermove', onPointerMove, { passive: false });
  window.addEventListener('pointerup', onPointerUp);
  window.addEventListener('pointercancel', cancelPointer);
};

const columnName = key => (key === NO_STAGE ? t('KANBAN.BOARD.NO_STAGE') : key);

const columnColor = key =>
  key === NO_STAGE ? '#8b8d98' : labelColors.value[key];

const hasFilters = computed(
  () =>
    !!(
      inboxId.value ||
      assigneeId.value ||
      search.value ||
      onlyOverdue.value ||
      onlyStale.value
    )
);

const clearFilters = () => {
  inboxId.value = '';
  assigneeId.value = '';
  search.value = '';
  onlyOverdue.value = false;
  onlyStale.value = false;
};

onMounted(async () => {
  await Promise.all([
    store.dispatch('labels/get'),
    store.dispatch('inboxes/get'),
    store.dispatch('agents/get'),
    KanbanSettingsApi.show()
      .then(({ data }) => {
        boardSettings.value = { stage_limits: {}, ...data };
      })
      .catch(() => {
        // Without the account board the legacy per-user columns still work.
      }),
  ]);
  reload();
  boardReady = true;
  intervalTimer = setInterval(silentRefresh, AUTO_REFRESH_MS);
  clockTimer = setInterval(() => {
    now.value = Date.now();
  }, 30000);
});

onBeforeUnmount(() => {
  clearTimeout(refreshTimer);
  clearInterval(intervalTimer);
  clearInterval(clockTimer);
  cancelPointer();
});

watch([status, inboxId, assigneeId], () => {
  updateUISettings({
    [filtersKey.value]: {
      status: status.value,
      inboxId: inboxId.value,
      assigneeId: assigneeId.value,
    },
  });
  reload();
});

watch(columnTitles, (next, prev) => {
  if (boardReady && JSON.stringify(next) !== JSON.stringify(prev)) reload();
});
</script>

<template>
  <section
    class="relative flex flex-col w-full h-full overflow-hidden bg-n-surface-1"
  >
    <header class="flex flex-col gap-3 px-6 pt-4 pb-3 border-b border-n-weak">
      <div class="flex items-center gap-2">
        <Icon icon="i-lucide-columns-3" class="size-5 text-n-slate-11" />
        <h1 class="mb-0 text-lg font-medium text-n-slate-12">
          {{ t('KANBAN.BOARD.TITLE') }}
        </h1>
        <span
          v-if="boardValue > 0"
          class="px-2 py-0.5 ml-1 text-xs font-medium rounded-md bg-n-alpha-2 text-n-teal-11"
          :title="t('KANBAN.BOARD.BOARD_VALUE')"
        >
          {{ formatMoney(boardValue) }}
        </span>
        <div class="flex items-center gap-2 ml-auto">
          <Button
            icon="i-lucide-refresh-cw"
            slate
            faded
            sm
            :title="t('KANBAN.BOARD.REFRESH')"
            @click="reload"
          />
          <Button
            icon="i-lucide-calendar-clock"
            slate
            :faded="!showAgenda"
            sm
            :label="t('KANBAN.BOARD.AGENDA')"
            @click="showAgenda = !showAgenda"
          />
          <Button
            icon="i-lucide-settings-2"
            blue
            sm
            :label="t('KANBAN.BOARD.CONFIGURE')"
            @click="showConfig = !showConfig"
          />
        </div>
      </div>
      <div class="flex flex-wrap items-center gap-2">
        <div class="relative">
          <Icon
            icon="i-lucide-search"
            class="absolute -translate-y-1/2 pointer-events-none size-3.5 left-2 top-1/2 text-n-slate-10"
          />
          <input
            v-model="search"
            type="search"
            class="!w-52 !h-8 !py-0 !pr-2 !mb-0 text-sm border rounded-lg !pl-7 bg-n-solid-1 border-n-weak text-n-slate-12"
            :placeholder="t('KANBAN.BOARD.SEARCH')"
          />
        </div>
        <select
          v-model="inboxId"
          class="!w-auto !h-8 !py-0 !pl-2 !pr-8 !mb-0 text-sm border rounded-lg max-w-48 bg-n-solid-1 border-n-weak text-n-slate-12"
        >
          <option value="">{{ t('KANBAN.BOARD.ALL_INBOXES') }}</option>
          <option v-for="inbox in inboxes" :key="inbox.id" :value="inbox.id">
            {{ inbox.name }}
          </option>
        </select>
        <select
          v-model="assigneeId"
          class="!w-auto !h-8 !py-0 !pl-2 !pr-8 !mb-0 text-sm border rounded-lg max-w-48 bg-n-solid-1 border-n-weak text-n-slate-12"
        >
          <option value="">{{ t('KANBAN.BOARD.ALL_AGENTS') }}</option>
          <option :value="UNASSIGNED">{{ t('KANBAN.BOARD.UNASSIGNED') }}</option>
          <option v-for="agent in agents" :key="agent.id" :value="agent.id">
            {{ agent.name }}
          </option>
        </select>
        <select
          v-model="status"
          class="!w-auto !h-8 !py-0 !pl-2 !pr-8 !mb-0 text-sm border rounded-lg bg-n-solid-1 border-n-weak text-n-slate-12"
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
        <button
          type="button"
          class="flex items-center h-8 gap-1.5 px-2.5 text-sm border rounded-lg"
          :class="
            onlyOverdue
              ? 'border-n-ruby-9 text-n-ruby-11 bg-n-alpha-2'
              : 'border-n-weak text-n-slate-11'
          "
          @click="onlyOverdue = !onlyOverdue"
        >
          <Icon icon="i-lucide-alarm-clock-off" class="size-3.5" />
          {{ t('KANBAN.BOARD.ONLY_OVERDUE') }}
          <span
            v-if="overdueCount"
            class="px-1.5 rounded-full text-[11px] bg-n-ruby-9 text-white"
          >
            {{ overdueCount }}
          </span>
        </button>
        <button
          type="button"
          class="flex items-center h-8 gap-1.5 px-2.5 text-sm border rounded-lg"
          :class="
            onlyStale
              ? 'border-n-ruby-9 text-n-ruby-11 bg-n-alpha-2'
              : 'border-n-weak text-n-slate-11'
          "
          @click="onlyStale = !onlyStale"
        >
          <Icon icon="i-lucide-hourglass" class="size-3.5" />
          {{ t('KANBAN.BOARD.STALE') }}
          <span
            v-if="staleCount"
            class="px-1.5 rounded-full text-[11px] bg-n-ruby-9 text-white"
          >
            {{ staleCount }}
          </span>
        </button>
        <Button
          v-if="hasFilters"
          icon="i-lucide-x"
          slate
          ghost
          sm
          :label="t('KANBAN.BOARD.CLEAR_FILTERS')"
          @click="clearFilters"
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
      <p
        v-if="!isAdmin"
        class="flex items-center gap-1.5 mb-3 text-xs text-n-amber-11"
      >
        <Icon icon="i-lucide-lock-keyhole" class="size-3.5" />
        {{ t('KANBAN.BOARD.ADMIN_ONLY') }}
      </p>
      <p v-if="!allLabels.length" class="text-sm text-n-slate-11">
        {{ t('KANBAN.BOARD.NO_LABELS') }}
      </p>
      <div class="flex flex-wrap gap-2">
        <button
          v-for="label in allLabels"
          :key="label.id"
          type="button"
          class="flex items-center gap-2 px-3 py-1.5 text-sm border rounded-lg disabled:cursor-not-allowed"
          :class="
            columnTitles.includes(label.title)
              ? 'border-n-brand bg-n-alpha-2 text-n-slate-12'
              : 'border-n-weak text-n-slate-11'
          "
          :disabled="!isAdmin"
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
            :disabled="!isAdmin || index === 0"
            class="disabled:opacity-30"
            @click="moveColumn(title, -1)"
          >
            <Icon icon="i-lucide-chevron-left" class="size-3.5" />
          </button>
          {{ title }}
          <button
            type="button"
            :disabled="!isAdmin || index === columnTitles.length - 1"
            class="disabled:opacity-30"
            @click="moveColumn(title, 1)"
          >
            <Icon icon="i-lucide-chevron-right" class="size-3.5" />
          </button>
        </span>
      </div>
    </div>

    <div
      v-if="showConfig && columnTitles.length"
      class="px-6 py-4 border-b border-n-weak bg-n-solid-1"
    >
      <h2 class="mb-1 text-sm font-medium text-n-slate-12">
        {{ t('KANBAN.BOARD.STAGE_MESSAGES') }}
      </h2>
      <p class="mb-3 text-xs text-n-slate-11">
        {{ t('KANBAN.BOARD.STAGE_MESSAGES_HELP') }}
      </p>
      <div class="grid gap-3 sm:grid-cols-2 xl:grid-cols-3">
        <div
          v-for="title in columnTitles"
          :key="title"
          class="p-3 border rounded-lg border-n-weak"
        >
          <div class="flex items-center gap-2 mb-2 text-sm text-n-slate-12">
            <span
              class="rounded-full size-2.5"
              :style="{ backgroundColor: labelColors[title] }"
            />
            {{ title }}
          </div>
          <textarea
            :value="stageMessages[title]?.text || ''"
            rows="2"
            :disabled="!isAdmin"
            class="!mb-2 text-xs"
            :placeholder="t('KANBAN.BOARD.STAGE_MESSAGE_PLACEHOLDER')"
            @change="updateStageMessage(title, { text: $event.target.value })"
          />
          <label class="flex items-center gap-2 text-xs text-n-slate-11">
            <input
              type="checkbox"
              class="!mb-0"
              :checked="stageMessages[title]?.is_private !== false"
              :disabled="!isAdmin"
              @change="
                updateStageMessage(title, { is_private: $event.target.checked })
              "
            />
            {{ t('KANBAN.BOARD.STAGE_MESSAGE_PRIVATE') }}
          </label>
          <label class="flex items-center gap-2 mt-2 text-xs text-n-slate-11">
            <Icon icon="i-lucide-hourglass" class="size-3.5" />
            {{ t('KANBAN.BOARD.STAGE_LIMIT') }}
            <input
              type="number"
              min="1"
              max="365"
              class="!w-16 !h-7 !px-2 !py-0 !mb-0 text-xs"
              :value="stageLimits[title] || ''"
              :disabled="!isAdmin"
              @change="updateStageLimit(title, $event.target.value)"
            />
            {{ t('KANBAN.BOARD.STAGE_LIMIT_DAYS') }}
          </label>
        </div>
      </div>
    </div>

    <div
      v-if="!columnTitles.length && !showConfig"
      class="px-6 py-3 text-sm text-n-slate-11"
    >
      {{ t('KANBAN.BOARD.EMPTY_BOARD') }}
    </div>

    <div
      ref="board"
      class="flex flex-1 min-h-0 gap-4 p-4 overflow-x-auto"
      :class="{ 'cursor-grabbing select-none': drag.active }"
    >
      <div
        v-for="key in boardKeys"
        :key="key"
        :data-kanban-column="key"
        class="flex flex-col flex-shrink-0 h-full border w-72 rounded-xl bg-n-solid-2 transition-colors"
        :class="
          drag.active && drag.over === key && key !== drag.from
            ? 'border-n-brand bg-n-alpha-1'
            : 'border-n-weak'
        "
      >
        <div class="px-3 pt-3 pb-2">
          <div class="flex items-center gap-2">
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
              {{ columnTotal(key) }}
            </span>
          </div>
          <div
            v-if="columnValue(key) > 0"
            class="mt-1 text-xs font-medium text-n-teal-11"
          >
            {{ formatMoney(columnValue(key)) }}
          </div>
        </div>

        <div
          class="flex flex-col flex-1 min-h-0 gap-2 px-2 pb-2 overflow-y-auto"
        >
          <KanbanCard
            v-for="conversation in visibleItems(key)"
            :key="conversation.id"
            :conversation="conversation"
            :board-titles="columnTitles"
            :label-colors="labelColors"
            :inbox-name="inboxNames[conversation.inbox_id] || ''"
            :is-dragging="drag.active && drag.conversation?.id === conversation.id"
            :now="now"
            :stage="key"
            :stage-limit="stageLimits[key] || 0"
            @pointerdown="onCardPointerDown($event, conversation, key)"
            @save-value="value => saveAttribute(conversation, DEAL_VALUE_KEY, value)"
            @save-follow-up="
              value => saveAttribute(conversation, FOLLOW_UP_KEY, value)
            "
          />

          <p
            v-if="!columnState(key).loading && !visibleItems(key).length"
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

    <div
      v-if="drag.active && drag.conversation"
      class="fixed z-50 pointer-events-none rotate-2 shadow-xl"
      :style="{
        left: `${drag.x - drag.offsetX}px`,
        top: `${drag.y - drag.offsetY}px`,
        width: `${drag.width}px`,
      }"
    >
      <KanbanCard
        :conversation="drag.conversation"
        :board-titles="columnTitles"
        :label-colors="labelColors"
        :inbox-name="inboxNames[drag.conversation.inbox_id] || ''"
      />
    </div>

    <KanbanAgenda
      v-if="showAgenda"
      :inbox-id="inboxId"
      :assignee-id="assigneeId"
      :board-titles="columnTitles"
      :label-colors="labelColors"
      :now="now"
      :refresh-key="agendaRefreshKey"
      @close="showAgenda = false"
      @open="openConversation"
    />
  </section>
</template>
