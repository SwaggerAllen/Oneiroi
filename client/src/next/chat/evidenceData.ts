import type { TurnLearning } from '../../api/types';

const at = '2026-12-11T20:24:00Z';
const target = 'journal/2026-12-10/1';
const evidence = {
  revision: '4',
  pinned: false,
  deduplicated: true,
  budget: { lines: 8, tokens: 1500, spent: 124, outcome: 'ranked' },
  origins: [
    { origin: 'cited', path: [] },
    { origin: 'workspace', alias: 'snapshot/9', anchor: 'section-1', pin: '1bc8', path: [] },
    { origin: 'learned', path: [{ from: 'bookmark/1', to: target, label: 'learned' }] },
  ],
};

export const turnLearning: TurnLearning = {
  turn_ref: 't-2',
  identity: 'transcript/main-1/t-2',
  reading: 'list',
  provenance: 'live',
  facts: [
    { target, stage: 'considered', via: 'index', at, evidence },
    { target, stage: 'returned', via: 'index', at, evidence },
    { target, stage: 'read', via: 'journal_read', at, evidence: null },
    { target, stage: 'used', via: 'reply', at, evidence: { routes: [
      { via: 'reply', at, evidence: null },
      { via: 'feedback', at, evidence: null },
    ] } },
    { target: 'bookmark/1', stage: 'used', via: 'feedback', at, evidence: null },
    { target: 'commitment/2', stage: 'carried', via: 'promised', at, evidence: null },
  ],
  cited: [{ target, source: 'both' }, { target: 'bookmark/1', source: 'list' }],
  changes: [
    { from: 1, to: target, step: 'tick', before: 0.2, after: 0.18 },
    { from: target, to: 1, step: 'co-use', before: null, after: 0.1 },
    { from: target, to: 'transcript/main-1/t-2', step: 'turn', before: null, after: 0.2 },
  ],
};
