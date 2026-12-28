import type { TraversalRun, TraversalRuns } from '../../api/types';

// Traversal runs as the server answers them, already projected for the
// witness (kumbukumbu#152): for stories and tests alike.

const at = '2026-12-11T20:24:00Z';

/** Default context's run for the index (kumbukumbu#154). */
export const indexRun: TraversalRun = {
  id: 'run-1',
  origin: 'default_context',
  expression: '[lily:bookmark/12, lily:bookmark/7] | {citation=all, memory=all} [lily:bookmark/3, lily:bookmark/40]',
  at,
  turn_ref: 't-2',
  refused: null,
  continues: null,
  hops: [
    {
      hop: 1,
      term: '[lily:bookmark/3, lily:bookmark/40]',
      items: [
        {
          citation: 'lily:bookmark/3',
          kind: 'bookmark',
          rating: 0.82,
          route: { start: 'lily:bookmark/12', steps: [{ from: 'lily:bookmark/12', to: 'lily:bookmark/3', type: 'memory', label: 'learned', via: null, score: 0.62 }] },
          route_count: 2,
          routes: [{ start: 'lily:bookmark/7', steps: [{ from: 'lily:bookmark/7', to: 'lily:bookmark/3', type: 'citation', label: 'co-cited by', via: 'lily:doc/notes', score: 0.2 }] }],
          line: 'The morning the river froze.',
          private: false,
        },
        {
          citation: 'lily:bookmark/40',
          kind: 'bookmark',
          rating: 0.31,
          route: { start: 'lily:bookmark/7', steps: [{ from: 'lily:bookmark/7', to: 'lily:bookmark/40', type: 'citation', label: 'cites', via: null, score: 0.31 }] },
          route_count: 1,
          routes: [],
          line: null,
          private: true,
        },
      ],
    },
  ],
  documents: [],
  cuts: [],
  revisits: 1,
  reached: 4,
  filtered: 1,
  notices: [],
  splat: null,
};

/** A traversal she wrote, two hops, with a cut that bit. */
export const toolRun: TraversalRun = {
  id: 'run-2',
  origin: 'tool',
  expression: 'lily:bookmark/3 | lily:transcript/** | {dir=in} (lily:bookmark/*)',
  at,
  turn_ref: 't-2',
  refused: null,
  continues: null,
  hops: [
    {
      hop: 1,
      term: 'lily:transcript/**',
      items: [
        {
          citation: 'lily:transcript/main-1/t-1',
          kind: 'turn',
          rating: 0,
          route: { start: 'lily:bookmark/3', steps: [{ from: 'lily:bookmark/3', to: 'lily:transcript/main-1/t-1', type: 'citation', label: 'spans', via: null, score: 0 }] },
          route_count: 1,
          routes: [],
          line: null,
          private: false,
        },
      ],
    },
    { hop: 2, term: '(lily:bookmark/*)', items: [] },
  ],
  documents: ['lily:doc/river'],
  cuts: [{ kind: 'fanout', hop: 1, held_back: 3, source: 'lily:bookmark/3' }],
  revisits: 0,
  reached: 5,
  filtered: 0,
  notices: ['lily:bookmark/9 was left out: it is no longer one you can open.'],
  splat: null,
};

/** A traversal refused before it ran (kumbukumbu#151). */
export const refusedRun: TraversalRun = {
  id: 'run-3',
  origin: 'tool',
  expression: 'lily:bookmark/3 | {depth=2} lily:bookmark/*',
  at,
  turn_ref: 't-2',
  refused: 'unknown key `depth`',
  continues: null,
  hops: [],
  documents: [],
  cuts: [],
  revisits: 0,
  reached: 0,
  filtered: 0,
  notices: [],
  splat: null,
};

/** A splat she ran with the tool for an audience (kumbukumbu/traversal#6, brain/bookmarks#2): its expression, whose it is, the audience and the withheld line, each entry sealed from the reader already left out. */
export const splatRun: TraversalRun = {
  id: 'run-4',
  origin: 'tool',
  expression: '[lily:bookmark/12] | {citation=positive, memory=positive, dir=out} **',
  at,
  turn_ref: 't-2',
  refused: null,
  continues: null,
  hops: [
    {
      hop: 1,
      term: '**',
      items: [
        {
          citation: 'lily:bookmark/3',
          kind: 'bookmark',
          rating: 0.5,
          route: { start: 'lily:bookmark/12', steps: [{ from: 'lily:bookmark/12', to: 'lily:bookmark/3', type: 'citation', label: 'cites', via: null, score: 0.5 }] },
          route_count: 1,
          routes: [],
          line: 'The morning the river froze.',
          private: false,
        },
      ],
    },
  ],
  documents: [],
  cuts: [],
  revisits: 0,
  reached: 1,
  filtered: 0,
  notices: [],
  splat: {
    whose: 'hers',
    audience: 'household',
    withheld: [{ citation: 'lily:bookmark/40', domains: ['duet'], decision: 'dec-7' }],
  },
};

/** Default context's splat for the index: the platform's expression, no audience, nothing withheld. */
export const indexSplatRun: TraversalRun = {
  ...indexRun,
  id: 'run-5',
  splat: { whose: 'platform', audience: null, withheld: [] },
};

export const traversals: TraversalRuns = { runs: [indexRun, toolRun, refusedRun] };
export const noTraversals: TraversalRuns = { runs: [] };
