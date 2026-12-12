import type { Invite, InviteDefaults, OperatorItem, Platform, SpanRow } from '../../api/client';
import type { OpsResident, TriagedReport, SnapshotRebuild, SnapshotVerify } from '../../api/types';
import { LONG } from '../../stories/data';

// The operator's stories' data: shapes from Operator.test.tsx, grown a little.

export const platform: Platform = {
  gate: { state: 'invite', note: 'the alpha', set_by: 'a1', set_at: '2026-11-01T09:00:00Z' },
  roles: [
    { account_id: 'a1', email: 'op@example.com', role: 'super_admin', note: null, granted_by: null, granted_at: '2026-10-01T00:00:00Z' },
    { account_id: 'a2', email: 'help@example.com', role: 'admin', note: 'support', granted_by: 'a1', granted_at: '2026-10-02T00:00:00Z' },
  ],
  triage: { slug: 'mira', from: 'setting', note: 'she reads them first', set_by: 'a1', set_at: '2026-11-05T00:00:00Z' },
  restarts: [
    { number: 2, commit: 'abc1234', previous: '9f8e7d6', changed: true, booted_at: '2026-11-29T22:00:00Z', line: 'Booted abc1234 (was 9f8e7d6) at 22:00.' },
    { number: 1, commit: '9f8e7d6', previous: null, changed: false, booted_at: '2026-11-28T08:00:00Z', line: 'Booted 9f8e7d6 at 08:00.' },
  ],
  span_policy: { mode: 'sample', slow_ms: 250, sample_percent: 5 },
  span_policies: [
    { mode: 'sample', slow_ms: 250, sample_percent: 5, note: 'traffic grew', set_by: 'a1', set_at: '2026-11-20T00:00:00Z' },
    { mode: 'all', slow_ms: 250, sample_percent: 1, note: 'small platform', set_by: 'a1', set_at: '2026-11-01T00:00:00Z' },
  ],
};

export const defaults: InviteDefaults = { plan: 'alpha', price_nanos: 20_000_000_000, discount_pct: 100, term_days: 90, uses: 1, expires_at: null };

export const invite: Invite = {
  id: 'i1',
  plan: 'alpha',
  list_price_nanos: 20_000_000_000,
  discount_pct: 100,
  price_nanos: 0,
  term_days: 90,
  uses: 1,
  redeemed: 0,
  expires_at: null,
  note: 'for Sam',
  issued_at: '2026-11-01T00:00:00Z',
  revoked_at: null,
  revoke_note: null,
};

export const invites: Invite[] = [
  invite,
  { ...invite, id: 'i2', note: 'for the reading group', uses: 5, redeemed: 5 },
  { ...invite, id: 'i3', note: 'old code', revoked_at: '2026-11-10T00:00:00Z', revoke_note: 'not needed' },
];

export const report: TriagedReport = {
  number: 7,
  kind: 'bug',
  surface: 'chat',
  body: 'It froze.',
  trace_id: 't-1',
  author_kind: 'witness',
  author_id: null,
  account_id: 'a-1',
  resident_id: null,
  status: 'new',
  note: null,
  filed_at: '2026-11-09T00:00:00Z',
  moved_at: null,
  moved_by: null,
  candidate: null,
  memory: null,
};

export const reports: TriagedReport[] = [
  report,
  {
    ...report,
    number: 8,
    kind: 'feature_request',
    surface: 'records',
    body: 'Let me sort by date.',
    status: 'in_work',
    note: 'looking',
    candidate: {
      source: 8,
      disposition: 'accepted_as_task',
      duplicate_of: null,
      delivered_by: null,
      task: 23,
      note: 'the records sort is ours to build',
      by: 'resident:r1',
      at: '2026-11-10T00:00:00Z',
    },
  },
  { ...report, number: 9, body: LONG, status: 'resolved', note: 'fixed in #120' },
];

export const item: OperatorItem = {
  number: 12,
  what: 'Rotate the Gitea admin token',
  why: 'It expires on Friday; see https://example.com/runbook',
  raised_by: 'agent',
  links: ['https://example.com/issue/12'],
  key: null,
  status: 'open',
  note: null,
  raised_at: '2026-11-29T10:00:00Z',
  closed_at: null,
  closed_by: null,
};

export const closed: OperatorItem = { ...item, number: 9, what: 'Restart the reader', status: 'done', note: 'restarted', closed_at: '2026-11-28T10:00:00Z', closed_by: 'a1' };

export const span: SpanRow = {
  at: '2026-11-30T09:00:00Z',
  kind: 'turn',
  name: 'Chat turn r1',
  subject_id: 'r1',
  trace_id: 't-9',
  duration_ms: 4200,
  db_count: 38,
  db_ms: 120,
  queue_ms: 3,
  exports: { 'SimaQian.write': { ms: 80, count: 4 }, 'Seshat.search': { ms: 300, count: 1 } },
  events: { written: 2 },
  failed: false,
  sampled: true,
};

// A resident's snapshot (client#25): the residents and each answer's shape.
export const residents: OpsResident[] = [
  { id: '6d1f2a90-0000-4000-8000-000000000001', name: 'Lily', household: 'strut', witness: 'Andrew', snapshotted: true },
  { id: '6d1f2a90-0000-4000-8000-000000000002', name: 'Scarlett', household: 'strut', witness: 'Andrew', snapshotted: true },
  { id: '6d1f2a90-0000-4000-8000-000000000003', name: 'Wren', household: null, witness: null, snapshotted: false },
];

export const verifyMatches: SnapshotVerify = {
  resident_id: residents[0].id,
  snapshot: { present: true, version: 4120, decodes: true, error: null },
  head: 4120,
  events_folded: 4120,
  ms: 312,
  matches: true,
  differences: [],
};
export const verifyDiffers: SnapshotVerify = {
  ...verifyMatches,
  snapshot: { present: true, version: 4100, decodes: true, error: null },
  matches: false,
  differences: [
    { field: 'letters', detail: 'letters: 412 entries rebuilt, 410 in snapshot' },
    { field: 'commitments', detail: 'commitments: a map of 3 rebuilt, of 2 in snapshot' },
  ],
};
export const verifyUndecodable: SnapshotVerify = {
  ...verifyMatches,
  snapshot: { present: true, version: 3990, decodes: false, error: 'unknown field :lettres in the snapshot term' },
  matches: null,
};
export const verifyNone: SnapshotVerify = { ...verifyMatches, snapshot: { present: false, version: null, decodes: false, error: null }, matches: null };
export const rebuilt: SnapshotRebuild = { resident_id: residents[0].id, previous: { present: true, version: 3990, decodes: false }, recorded_version: 4120, events_folded: 4120, ms: 488 };
export const rebuiltNothing: SnapshotRebuild = { ...rebuilt, previous: { present: false, version: null, decodes: false }, recorded_version: null, events_folded: 0, ms: 4 };
