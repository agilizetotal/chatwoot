import {
  NO_STAGE,
  UNASSIGNED,
  buildColumnFilter,
  dealValue,
  followUpOf,
  followUpState,
  formatMoney,
  labelsAfterMove,
  matchesSearch,
  parseMoneyInput,
  renderStageMessage,
  stageOf,
  sumDealValues,
  toDateTimeLocal,
} from '../kanbanHelpers';

const board = ['lead', 'proposta', 'fechado'];
const conv = (overrides = {}) => ({
  id: 7,
  labels: [],
  custom_attributes: {},
  meta: { sender: { name: 'Maria Souza', phone_number: '+5511999990000' } },
  last_non_activity_message: { content: 'Quero um orçamento' },
  ...overrides,
});

describe('stageOf', () => {
  it('returns the first board label in board order', () => {
    expect(stageOf(conv({ labels: ['vip', 'fechado', 'lead'] }), board)).toBe(
      'lead'
    );
  });
  it('falls back to the no-stage column', () => {
    expect(stageOf(conv({ labels: ['vip'] }), board)).toBe(NO_STAGE);
    expect(stageOf(conv({ labels: undefined }), board)).toBe(NO_STAGE);
  });
});

describe('labelsAfterMove', () => {
  it('swaps the board label and keeps the others', () => {
    expect(
      labelsAfterMove(conv({ labels: ['vip', 'lead'] }), board, 'proposta')
    ).toEqual(['vip', 'proposta']);
  });
  it('drops every board label when moved to no stage', () => {
    expect(
      labelsAfterMove(
        conv({ labels: ['lead', 'vip', 'fechado'] }),
        board,
        NO_STAGE
      )
    ).toEqual(['vip']);
  });
});

describe('buildColumnFilter', () => {
  it('filters a stage column by its label and status', () => {
    expect(
      buildColumnFilter({ key: 'lead', boardTitles: board, status: 'open' })
    ).toEqual([
      {
        attribute_key: 'labels',
        filter_operator: 'equal_to',
        values: ['lead'],
        query_operator: 'and',
      },
      {
        attribute_key: 'status',
        filter_operator: 'equal_to',
        values: ['open'],
      },
    ]);
  });
  it('builds the no-stage column as none of the board labels', () => {
    const [labels] = buildColumnFilter({
      key: NO_STAGE,
      boardTitles: board,
      status: 'all',
    });
    expect(labels).toEqual({
      attribute_key: 'labels',
      filter_operator: 'not_equal_to',
      values: board,
    });
  });
  it('adds inbox and agent filters, chained with and', () => {
    const payload = buildColumnFilter({
      key: 'lead',
      boardTitles: board,
      status: 'all',
      inboxId: '3',
      assigneeId: UNASSIGNED,
    });
    expect(payload.map(c => c.attribute_key)).toEqual([
      'labels',
      'inbox_id',
      'assignee_id',
    ]);
    expect(payload[1].values).toEqual([3]);
    expect(payload[2].filter_operator).toBe('is_not_present');
    expect(payload[0].query_operator).toBe('and');
    expect(payload[1].query_operator).toBe('and');
    expect(payload[2].query_operator).toBeUndefined();
  });
});

describe('deal value', () => {
  it.each([
    [1500, 1500],
    ['1.500', 1500],
    ['1.500,50', 1500.5],
    ['1500,5', 1500.5],
    ['1500.75', 1500.75],
    ['R$ 2.345.678,90', 2345678.9],
    ['', null],
    ['abc', null],
  ])('reads %p as %p', (raw, expected) => {
    expect(dealValue(conv({ custom_attributes: { valor: raw } }))).toBe(
      expected
    );
  });
  it('sums only conversations with a value', () => {
    expect(
      sumDealValues([
        conv({ custom_attributes: { valor: 100 } }),
        conv(),
        conv({ custom_attributes: { valor: '50,5' } }),
      ])
    ).toBe(150.5);
  });
  it('parses what agents type', () => {
    expect(parseMoneyInput('12.345,67')).toBe(12345.67);
    expect(parseMoneyInput('   ')).toBeNull();
  });
  it('formats in reais, with cents only when there are any', () => {
    expect(formatMoney(4500).replace(/\s/g, ' ')).toBe('R$ 4.500');
    expect(formatMoney(12345.67).replace(/\s/g, ' ')).toBe('R$ 12.345,67');
  });
});

describe('follow-up', () => {
  const now = new Date('2026-01-10T12:00:00Z').getTime();
  it('reads the stored date', () => {
    expect(
      followUpOf(
        conv({ custom_attributes: { follow_up: '2026-01-10T15:00:00Z' } })
      ).toISOString()
    ).toBe('2026-01-10T15:00:00.000Z');
    expect(
      followUpOf(conv({ custom_attributes: { follow_up: 'x' } }))
    ).toBeNull();
  });
  it('classifies overdue, soon and later', () => {
    expect(followUpState(new Date(now - 1000), now)).toBe('overdue');
    expect(followUpState(new Date(now + 3600e3), now)).toBe('soon');
    expect(followUpState(new Date(now + 3 * 86400e3), now)).toBe('later');
    expect(followUpState(null, now)).toBeNull();
  });
  it('formats a value for datetime-local inputs', () => {
    expect(toDateTimeLocal(new Date(2026, 0, 5, 9, 7))).toBe(
      '2026-01-05T09:07'
    );
  });
});

describe('renderStageMessage', () => {
  it('fills the variables', () => {
    const c = conv({ custom_attributes: { valor: 1500 } });
    expect(
      renderStageMessage(
        'Oi {{nome}} ({{ nome_completo }}), etapa {{etapa}}: {{valor}} {{outra}}',
        c,
        'proposta'
      ).replace(/\s/g, ' ')
    ).toBe('Oi Maria (Maria Souza), etapa proposta: R$ 1.500 {{outra}}');
  });
  it('returns empty for an empty template', () => {
    expect(renderStageMessage('  ', conv(), 'x')).toBe('');
    expect(renderStageMessage(undefined, conv(), 'x')).toBe('');
  });
});

describe('matchesSearch', () => {
  it('matches name, phone, id and message, ignoring case', () => {
    expect(matchesSearch(conv(), 'maria')).toBe(true);
    expect(matchesSearch(conv(), '99999')).toBe(true);
    expect(matchesSearch(conv(), '#7')).toBe(true);
    expect(matchesSearch(conv(), 'ORÇAMENTO')).toBe(true);
    expect(matchesSearch(conv(), 'joão')).toBe(false);
    expect(matchesSearch(conv(), '')).toBe(true);
  });
});
