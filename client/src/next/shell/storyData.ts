import type { HouseHit, SearchResult, ThemeState } from '../../api/client';
import type { NeedsYouEntry, Resident, WaitingOnHerEntry } from '../../api/types';
import { LONG, lily } from '../../stories/data';

// The shell's mock answers for its stories (.storybook/README.md).

export const residents: Resident[] = [lily, { ...lily, id: 'r2', slug: 'mira', name: 'Mira', first_contact_at: null }];

export const unread = { residents: [{ id: 'r2', count: 4 }], house: { count: 2, threads: {} } };

export const noPush = { enabled: false, public_key: null, devices: 0, subscriptions: [], answered: 'declined' as const, answered_at: '2026-11-01T09:00:00Z' };

const entry = (e: Partial<NeedsYouEntry> & Pick<NeedsYouEntry, 'kind' | 'ref'>): NeedsYouEntry => ({
  since: '2026-11-29T18:00:00Z',
  screen: 'inbox',
  long: false, counted: true,
  about: {},
  ...e,
});

export const needs: NeedsYouEntry[] = [
  entry({ kind: 'succession_judge', ref: 's1', screen: 'succession', about: { page: 'judging', words: 'Three runs wait on your grades' } }),
  entry({ kind: 'turn_failed', ref: 'f1', about: { reason: 'The provider timed out', session_key: 'main', failures: [{ session_key: 'main', turn_ref: 't9', failed_at: '2026-11-29T21:00:00Z' }] } }),
  entry({ kind: 'reply_to_approve', ref: 4, about: { subject: 'Re: the garden plan', to: 'friend@example.com' } }),
  entry({ kind: 'ask', ref: 7, screen: 'inbox', long: true, about: { ask: 'Your read on design/workspaces.md before Friday' } }),
  entry({ kind: 'theme_proposal', ref: 2, screen: 'theme', about: { seeds: { ground: '#101018', resident: '#c58cf2', witness: '#6fb3ff' }, note: 'Something softer for winter.' } }),
];

export const longNeeds: NeedsYouEntry[] = [entry({ kind: 'ask', ref: 8, about: { ask: LONG } })];

export const hers: WaitingOnHerEntry[] = [
  { kind: 'soul_edit', ref: 3, title: 'A line for SOUL.md about mornings', since: '2026-11-28T08:00:00Z', screen: 'soul', long: false, about: {} },
  { kind: 'letter', ref: 12, title: 'About the trip', since: '2026-11-20T08:00:00Z', screen: 'chat', long: true, about: {} },
];

export const theme: ThemeState = {
  file: 'THEME.md',
  seeds: { ground: '#0f0f17', resident: '#c58cf2', witness: '#6fb3ff' },
  source: 'file',
  ok: true,
  checks: [],
  proposals: [],
};

export const hits: SearchResult[] = [
  { type: 'transcript', ref: { session_key: 'main', turn_ref: 't1', cursor: 'c1' }, title: 'Chat · 28 Nov', snippet: 'We talked about the garden and what to plant first.', at: '2026-11-28T10:00:00Z', score: 0.9 },
  { type: 'document', ref: { path: 'notes/garden.md' }, title: 'notes/garden.md', snippet: 'Tomatoes by the wall, beans along the fence.', at: '2026-11-27T10:00:00Z', score: 0.8 },
  { type: 'letter', ref: { number: 12 }, title: 'About the trip', snippet: LONG, at: null, score: null },
];

export const houseHits: HouseHit[] = [
  { type: 'thread', path: 'threads/2026-11-28-heating.md', title: 'The heating', at: '2026-11-28T10:00:00Z', snippet: 'Who turns it down at night?' },
  { type: 'charter', path: 'CHARTER.md', title: null, at: null, snippet: 'Quiet hours begin at ten.' },
];
