import type { GatedTaskPage, GateSheet, PluggedActivity, QueueOverview, ScheduledTask, TemplateSchedules } from '../../api/types';
import type { ApiMocks } from '../../stories/mockApi';
import { activity, housePlugins, overview, queueApi, taskPage } from './storyData';

// Task #150's stories' data: the gate sheet, a plugin's facts on a step,
// a scheduled task, the activity plugins and the schedules that name a template.

const merge = (extra: Partial<PluggedActivity> = {}): PluggedActivity =>
  activity(2, { act_id: '1.3', name: 'Merge', type: 'merge', assignee: 'platform', status: 'pending', view: 'waiting', action: 'merge', destination: 'staging', artifact: 'github:pr/201', gated: true, ...extra });

/** A review in front of a merge (sunna/queue#28), a draft with a suggested review and settings (sunna/queue#29, #36). */
export const gatedTaskPage: GatedTaskPage = {
  ...taskPage,
  task: { ...taskPage.task, open_layer: 1 },
  layers: [
    [{ ...activity(0), plugin: 'queue.draft@1', suggested_reviews: [{ words: 'This plugin suggests a review after it.' }], settings: [{ key: 'words', label: 'Your words for her', set: true, readable: true, value: 'How did the call go?', witness_only: true }] } as PluggedActivity],
    [{ ...activity(1, { action: 'merge', destination: 'staging', artifact: 'github:pr/201' }), plugin: 'queue.review@1' } as PluggedActivity],
    [merge({ plugin: 'queue.merge@1' })],
  ],
  gates: {
    reviews: [
      {
        act_id: '1.2',
        name: 'Review',
        holder: 'witness:a1',
        layer: 2,
        state: 'pending',
        line: 'pending · layer 2',
        guards: '1.3',
        drop: { offered: true, refusal: null },
        add_before: { offered: true, refusal: null },
        add_after: { offered: true, refusal: null },
        drop_consequence: null,
      },
    ],
    dropped: [],
  },
};

const deliverReview = {
  act_id: '7.2',
  name: "The day's interactions",
  holder: 'witness:a1',
  layer: 2,
  state: 'pending' as const,
  line: 'pending · layer 2',
  guards: '7.3',
  drop: { offered: true, refusal: null },
  add_before: { offered: true, refusal: null },
  add_after: { offered: true, refusal: null },
  drop_consequence:
    'Dropping this review moves your decisions onto the delivery step: nothing is sent without your approval of each interaction, which is what makes each send your endorsement. Each interaction still needs your own approval.',
};

/** Influencer's review, its drop sheet showing the endorsement consequence (xenia#29, A32). */
export const influencerTaskPage: GatedTaskPage = {
  ...gatedTaskPage,
  task: { ...gatedTaskPage.task, number: 7, title: "Tuesday's presence", schedule: { key: 'community', label: 'Community', occurrence: '2026-12-29' }, timing: { scheduled_for: '2026-12-29T18:00:00Z', time_zone: 'America/Los_Angeles', closes_at: '2026-12-30T18:00:00Z' } } as ScheduledTask,
  gates: { reviews: [deliverReview], dropped: [] },
};

/** Every row the sheet draws (sunna/queue#29): decided, waived, skipped, ran, and a drop with Add a gate here. */
export const everyGateSheet: GateSheet = {
  reviews: [
    { ...deliverReview, act_id: '2.1', name: 'Design review', state: 'decided', line: 'approved by Andrew: reads right', guards: null, drop: { offered: false, refusal: '2.1 already approved; reopen it to change it' }, drop_consequence: null },
    { ...deliverReview, act_id: '3.1', name: 'As-built', state: 'active', holder: 'resident:r1', line: 'reviewing', guards: null, drop_consequence: null },
    { ...deliverReview, act_id: '4.1', name: 'Peer review', state: 'waived', holder: 'resident:r2', line: 'waived by Scarlett Dec 3 09:00: covered by 3.1', guards: null, drop: { offered: false, refusal: null }, drop_consequence: null },
    { ...deliverReview, act_id: '5.1', name: 'Optional read', state: 'skipped', line: 'skipped by Andrew: not today', guards: null, drop: { offered: false, refusal: null }, drop_consequence: null },
    { ...deliverReview, act_id: '6.1', name: 'Merge review', state: 'ran', line: 'approved by Andrew: merge it', guards: '6.2', drop: { offered: false, refusal: '6.1 already ran' }, add_before: { offered: false, refusal: '6.2 already ran; there is nothing in front of it to guard' }, drop_consequence: null },
  ],
  dropped: [
    {
      drop_id: 'd1',
      review: { act_id: '7.1', artifact: 'github:pr/201', destination: 'staging', action: 'merge' },
      guarded: '7.2',
      actor: 'witness:a1',
      note: 'a one-line fix',
      at: '2026-12-03T09:00:00Z',
      line: 'dropped by Andrew Dec 3 09:00: a one-line fix',
      ended: null,
      add_here: { offered: true, refusal: null },
    },
  ],
};

/** What a resident sees (A13): a drop refused, naming the witness. */
export const residentGateSheet: GateSheet = {
  reviews: gatedTaskPage.gates?.reviews.map((r) => ({ ...r, drop: { offered: false, refusal: "a drop is the witness's: ask him with a queue question" } })) ?? [],
  dropped: [],
};

export const residentOverview: QueueOverview = { ...overview, me: 'resident:r2' };

/** A step's settings as another member reads them (A86): set, never what they say. */
export const settingsHidden: GatedTaskPage = {
  ...gatedTaskPage,
  layers: [[{ ...(gatedTaskPage.layers[0][0] as PluggedActivity), settings: [{ key: 'words', label: 'Your words for her', set: true, readable: false, value: null, witness_only: true }] } as PluggedActivity], ...gatedTaskPage.layers.slice(1)],
};

/** The house's templates with their plugins (sunna/queue#27) and open roles (sunna/queue#36). */
export const pluggedOverview: QueueOverview = {
  ...overview,
  projects: [...overview.projects, { slug: 'community', name: 'Community', owner: 'witness:a1', status: 'open', opened_at: '2026-12-01T10:00:00Z', closed_at: null, note: null }],
  templates: [
    ...overview.templates,
    {
      name: 'influencer-day',
      title: "A day's presence",
      defined_at: '2026-12-01T10:00:00Z',
      layers: [
        [{ name: 'Pass', type: 'influencer-pass', plugin: 'influencer.pass@1', assignee: 'resident:r1' } as never],
        [{ name: "The day's interactions", type: 'review', assignee: 'witness:a1', artifact: 'folder:pass', destination: 'substack', action: 'send' }],
        [{ name: 'Deliver', type: 'send', plugin: 'influencer.deliver@1', assignee: 'platform', artifact: 'folder:pass', destination: 'substack' } as never],
      ],
    },
    {
      name: 'doc-to-pr',
      title: 'A document to a pull request',
      defined_at: '2026-12-01T10:00:00Z',
      layers: [[{ name: 'Draft', type: 'draft', role: 'author' }], [{ name: 'Transfer', type: 'decision-transfer', role: 'builder' }]],
    },
  ],
};

export const schedules: TemplateSchedules = {
  zone: 'America/Los_Angeles',
  schedules: [
    {
      key: 'community',
      label: 'Community',
      time: '10:00',
      clock: { kind: 'resident', resident_id: 'r1', name: 'Lily', zone: 'America/Los_Angeles' },
      template: 'influencer-day',
      project: 'community',
      holders: {},
      settings: [],
      holds: { quiet_hours: true, digest: false },
      last_day: '2026-12-28',
      last_outcome: 'happened',
    },
    {
      key: 'evening',
      label: 'Evening',
      time: '19:00',
      clock: { kind: 'household', zone: 'America/Los_Angeles' },
      template: 'house-checkin',
      project: 'check-ins',
      holders: {},
      settings: [],
      holds: { quiet_hours: false, digest: false },
      last_day: null,
      last_outcome: null,
    },
  ],
};

export const pluginApi: ApiMocks = {
  ...queueApi,
  queue: pluggedOverview,
  queueTask: gatedTaskPage,
  queueGate: { ok: true },
  queueTemplateGates: everyGateSheet,
  queueTemplateGate: { ok: true },
  activityPlugins: housePlugins,
  enableActivityPlugin: { ok: true },
  disableActivityPlugin: { ok: true },
  templateSchedules: schedules,
  setTemplateSchedule: { ok: true },
  removeTemplateSchedule: { ok: true },
};
