// Pure helpers for the Kanban board (agilizetotal fork). Kept free of Vue and
// the store so the board's rules can be unit tested on their own.

export const NO_STAGE = '__no_stage__';
export const UNASSIGNED = 'unassigned';
export const DEAL_VALUE_KEY = 'valor';

/** The board column a conversation belongs to: its first board label. */
export const stageOf = (conversation, boardTitles) =>
  boardTitles.find(title => conversation.labels?.includes(title)) || NO_STAGE;

/**
 * Labels a conversation should carry after being dropped on `toKey`: every
 * label that is not a board column survives, and the target column's label is
 * added (none for the "no stage" column).
 */
export const labelsAfterMove = (conversation, boardTitles, toKey) => {
  const board = new Set(boardTitles);
  const kept = (conversation.labels || []).filter(label => !board.has(label));
  return toKey === NO_STAGE ? kept : [...kept, toKey];
};

/**
 * Builds the payload of POST /conversations/filter for one column. The filter
 * API counts on the server, so each column gets its real total, and the
 * "no stage" column is "none of the board labels".
 */
export const buildColumnFilter = ({
  key,
  boardTitles,
  status,
  inboxId,
  assigneeId,
}) => {
  const conditions = [];
  if (key === NO_STAGE) {
    if (boardTitles.length) {
      conditions.push({
        attribute_key: 'labels',
        filter_operator: 'not_equal_to',
        values: [...boardTitles],
      });
    }
  } else {
    conditions.push({
      attribute_key: 'labels',
      filter_operator: 'equal_to',
      values: [key],
    });
  }
  if (status && status !== 'all') {
    conditions.push({
      attribute_key: 'status',
      filter_operator: 'equal_to',
      values: [status],
    });
  }
  if (inboxId) {
    conditions.push({
      attribute_key: 'inbox_id',
      filter_operator: 'equal_to',
      values: [Number(inboxId)],
    });
  }
  if (assigneeId === UNASSIGNED) {
    conditions.push({
      attribute_key: 'assignee_id',
      filter_operator: 'is_not_present',
      values: [],
    });
  } else if (assigneeId) {
    conditions.push({
      attribute_key: 'assignee_id',
      filter_operator: 'equal_to',
      values: [Number(assigneeId)],
    });
  }
  // The API wants "and" between conditions and nothing after the last one.
  return conditions.map((condition, index) =>
    index < conditions.length - 1
      ? { ...condition, query_operator: 'and' }
      : condition
  );
};

/** Deal value stored in the conversation's `valor` custom attribute. */
export const dealValue = conversation => {
  const raw = conversation.custom_attributes?.[DEAL_VALUE_KEY];
  if (raw === null || raw === undefined || raw === '') return null;
  // Text without a single digit is not a value (Number('') would be 0).
  if (typeof raw !== 'number' && !/\d/.test(String(raw))) return null;
  const number =
    typeof raw === 'number'
      ? raw
      : Number(
          String(raw)
            .replace(/[^\d,.-]/g, '')
            .replace(/\.(?=\d{3}(\D|$))/g, '')
            .replace(',', '.')
        );
  return Number.isFinite(number) ? number : null;
};

export const sumDealValues = conversations =>
  conversations.reduce((total, c) => total + (dealValue(c) || 0), 0);

export const formatMoney = (value, locale = 'pt-BR', currency = 'BRL') =>
  new Intl.NumberFormat(locale, {
    style: 'currency',
    currency,
    minimumFractionDigits: 0,
    maximumFractionDigits: 2,
  }).format(value || 0);

/** Parses what an agent types as a deal value ("1.500", "1500,50", "R$ 2 mil" is not supported). */
export const parseMoneyInput = text => {
  if (text === null || text === undefined) return null;
  const trimmed = String(text).trim();
  if (!trimmed) return null;
  return dealValue({ custom_attributes: { [DEAL_VALUE_KEY]: trimmed } });
};

/** Client-side search over the loaded cards: name, phone, email, id, last message. */
export const matchesSearch = (conversation, query) => {
  const q = (query || '').trim().toLowerCase();
  if (!q) return true;
  const sender = conversation.meta?.sender || {};
  const message =
    conversation.last_non_activity_message?.content ||
    conversation.messages?.[0]?.content ||
    '';
  return [
    sender.name,
    sender.phone_number,
    sender.email,
    `#${conversation.id}`,
    message,
  ]
    .filter(Boolean)
    .some(field => String(field).toLowerCase().includes(q));
};

// --- Scheduled follow-up -----------------------------------------------------
export const FOLLOW_UP_KEY = 'follow_up';
const HOUR = 60 * 60 * 1000;

/** The follow-up date stored on the conversation, or null. */
export const followUpOf = conversation => {
  const raw = conversation.custom_attributes?.[FOLLOW_UP_KEY];
  if (!raw) return null;
  const date = new Date(raw);
  return Number.isNaN(date.getTime()) ? null : date;
};

/** 'overdue' once the time passed, 'soon' within the next 24 h, else 'later'. */
export const followUpState = (date, now = Date.now()) => {
  if (!date) return null;
  const diff = date.getTime() - now;
  if (diff < 0) return 'overdue';
  if (diff <= 24 * HOUR) return 'soon';
  return 'later';
};

/** "em 3 horas" / "há 2 dias", in the agent's locale. */
export const relativeTime = (date, now = Date.now(), locale = 'pt-BR') => {
  const diff = date.getTime() - now;
  const abs = Math.abs(diff);
  const rtf = new Intl.RelativeTimeFormat(locale, { numeric: 'auto' });
  if (abs < HOUR) return rtf.format(Math.round(diff / 60000), 'minute');
  if (abs < 48 * HOUR) return rtf.format(Math.round(diff / HOUR), 'hour');
  return rtf.format(Math.round(diff / (24 * HOUR)), 'day');
};

/** Value for <input type="datetime-local"> in the browser's time zone. */
export const toDateTimeLocal = date => {
  if (!date) return '';
  const pad = n => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(
    date.getDate()
  )}T${pad(date.getHours())}:${pad(date.getMinutes())}`;
};

// --- Stage messages ----------------------------------------------------------
/**
 * Fills a stage message template. Supported variables: {{nome}} (first name),
 * {{nome_completo}}, {{etapa}} and {{valor}}.
 */
export const renderStageMessage = (template, conversation, stage) => {
  const fullName = conversation.meta?.sender?.name || '';
  const value = dealValue(conversation);
  const vars = {
    nome: fullName.split(/\s+/)[0] || '',
    nome_completo: fullName,
    etapa: stage || '',
    valor: value === null ? '' : formatMoney(value),
  };
  return String(template || '')
    .replace(/\{\{\s*(\w+)\s*\}\}/g, (match, name) =>
      name in vars ? vars[name] : match
    )
    .trim();
};

// --- Time in stage -----------------------------------------------------------
// The backend records when each label was added (Kanban::LabelSince).
export const LABEL_SINCE_KEY = 'kanban_label_since';
const DAY = 24 * HOUR;

/** When the conversation entered `stage`, or null when it is not known. */
export const stageSince = (conversation, stage) => {
  if (!stage || stage === NO_STAGE) return null;
  const raw = conversation.additional_attributes?.[LABEL_SINCE_KEY]?.[stage];
  if (!raw) return null;
  const date = new Date(raw);
  return Number.isNaN(date.getTime()) ? null : date;
};

/** Whole days since `date` (0 on the first day). */
export const daysSince = (date, now = Date.now()) =>
  date ? Math.max(0, Math.floor((now - date.getTime()) / DAY)) : 0;

/** True when the card has been in its stage for `limit` days or more. */
export const isStale = (conversation, stage, limit, now = Date.now()) => {
  if (!limit || limit <= 0) return false;
  const since = stageSince(conversation, stage);
  return !!since && daysSince(since, now) >= limit;
};

/** Copy of the conversation's label-since map with `stage` entered at `now`. */
export const withStageEntered = (conversation, stage, now = Date.now()) => ({
  ...(conversation.additional_attributes || {}),
  [LABEL_SINCE_KEY]: {
    ...(conversation.additional_attributes?.[LABEL_SINCE_KEY] || {}),
    [stage]: new Date(now).toISOString(),
  },
});

// --- Follow-up agenda --------------------------------------------------------
export const AGENDA_GROUPS = ['overdue', 'today', 'tomorrow', 'week', 'later'];

const startOfDay = time => {
  const date = new Date(time);
  date.setHours(0, 0, 0, 0);
  return date.getTime();
};

/** Which agenda group a follow-up date falls in, in the browser's time zone. */
export const agendaGroupOf = (date, now = Date.now()) => {
  const time = date.getTime();
  if (time < now) return 'overdue';
  const today = startOfDay(now);
  const day = startOfDay(time);
  if (day === today) return 'today';
  // Days are counted on calendar dates so daylight saving shifts do not matter.
  const days = Math.round((day - today) / DAY);
  if (days === 1) return 'tomorrow';
  if (days <= 7) return 'week';
  return 'later';
};

/** Groups agenda items ({ follow_up }) in AGENDA_GROUPS order, soonest first. */
export const groupFollowUps = (items, now = Date.now()) => {
  const groups = Object.fromEntries(AGENDA_GROUPS.map(name => [name, []]));
  items.forEach(item => {
    const date = new Date(item.follow_up);
    if (Number.isNaN(date.getTime())) return;
    groups[agendaGroupOf(date, now)].push({ ...item, date });
  });
  Object.values(groups).forEach(list => list.sort((a, b) => a.date - b.date));
  return groups;
};
