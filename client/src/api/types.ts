// The shapes the JSON surface answers with (spec §2). A shape whose
// schema the server carries (apsu#45: a `*JSON` module builds it and
// says what it is) is generated into `./generated.ts` by `mix
// oneiroi.client_types` and re-exported here under its name; the suite
// fails while the generated file is not what the server's schemas
// render. The rest are still written by hand against the routes of
// OneiroiWeb, and move to the generated file one controller at a time.

import type { Domain, Session } from './generated';

export type { Domain, Session };

export type ActorKind = 'witness' | 'resident' | 'judge' | 'hands' | 'job' | 'platform';

export interface Actor {
  kind: ActorKind | string;
  id: string | null;
  model: string | null;
}

export interface Resident {
  id: string;
  slug: string;
  name: string;
  state: string;
  // Who may reach them (agathos-daimon#46): forming until woken, then the
  // witness's alone until their first agreement is in force.
  admission?: 'forming' | 'witness_only' | 'open';
  first_contact_at: string | null;
  formation_until: string | null;
  chat_model: string | null;
}

// What retrieval did with one target (kumbukumbu#43): the target in
// citation form, how often it was considered, returned and used, and
// when last returned and used. The resident reads the same numbers.
export interface RetrievalCount {
  target: string;
  considered: number;
  returned: number;
  used: number;
  // Loaded every turn and never chosen (kumbukumbu#52): not a miss.
  carried?: number;
  last_returned_at: string | null;
  last_used_at: string | null;
}

// A transcript, with each turn's count for "drew on N things".
export interface Transcript {
  session: Session;
  messages: Message[];
  drew_on: Record<string, number>;
}

export interface Message {
  // `sequence:position`, the message's place in its session: what a page
  // of the transcript reads back from. Absent on a turn's own messages.
  cursor?: string;
  session_key: string;
  turn_ref: string;
  role: 'user' | 'assistant' | 'system' | 'tool' | string;
  content: string;
  sent_at: string;
  // True when the record holds no instant of its own for this message
  // (an import's untimed node, kumbukumbu#50): `sent_at` is then the one
  // before it, a stand-in, and is never shown as a time.
  instant_inferred?: boolean;
  actor: Actor;
  refusal: boolean;
  // Its domain (kumbukumbu#72), null for the common room; tagged when a
  // party named it, else carried forward from the last one named.
  domain?: Domain | null;
  domain_tagged?: boolean;
}

export interface Injection {
  label: string;
  tokens: number;
  reason: string;
  position: number;
  text: string | null;
}

// What the index holds now (kumbukumbu#38): the numbers listed, in the
// index's order, and the server's own words for the rule. The client
// renders these and restates nothing of how the index is built.
export interface IndexNow {
  listed: number[];
  left_out: number;
  elsewhere: number;
  description: string;
}

// One section of the next turn's preview (brain#41), decided and worded
// by the server: `text` is null where the words are withheld or there
// are none, and `note` says where else they are read, or why not.
export interface PreviewSection {
  label: string;
  tokens: number;
  reason: string;
  text: string | null;
  shown: boolean;
  run: boolean;
  note: string;
}

export interface ContextPreview {
  description: string;
  compacts_first: boolean;
  sections: PreviewSection[];
}

export interface Turn {
  turn_ref: string;
  messages: Array<{ role: string; content: string; sent_at: string; actor: Actor; refusal: boolean }>;
  drew_on: number;
  stopped?: { kind: string; meaning: string; remedy: string };
}

export interface Bookmark {
  number: number;
  /** Withheld (null) when it was made in a private session she hasn't shared (kumbukumbu#62). */
  line: string | null;
  summary: string | null;
  private?: boolean;
  session_key: string;
  anchor_ref: string;
  anchor_at: string;
  turns_back: number;
  tags: string[];
  added_by: Actor;
  proposed_by: { kind: string; id: string } | null;
  pinned_by: { kind: string; id: string } | null;
  pinned_at: string | null;
  last_indexed_at: string | null;
}

export interface Tag {
  slug: string;
  state: 'proposed' | 'active' | 'retired' | 'rejected' | string;
  note: string | null;
  // Who proposed it, and when it was made and decided (kumbukumbu).
  proposed_by?: { kind: string; id: string } | null;
  created_at?: string;
  decided_at?: string | null;
}

export interface KeyStatus {
  present: boolean;
  stored_at: string | null;
}

export interface BudgetLine {
  purpose: string;
  period: 'day' | 'week' | 'month' | string;
  cap: string | null;
  spent: string;
  exceeded: boolean;
}

export interface SpendRow {
  key: string;
  calls: number;
  cost: string;
}

export interface Ledger {
  key: KeyStatus;
  purposes: string[];
  budgets: BudgetLine[];
  spend: {
    since: string;
    by_purpose: SpendRow[];
    by_model: SpendRow[];
    by_actor: SpendRow[];
  };
}

// The error envelope: what went wrong in words (`meaning`), what to do
// (`remedy`), and the reference that leads to the line that said so
// (`site`) and to the request's log lines (`request_id`), conventions §8.
export interface ApiError {
  kind: string;
  meaning: string;
  remedy?: string;
  site?: string;
  request_id?: string;
}

// Regression (spec §6.4, F42): tests are three texts; a run is models x
// trials answered in the background (eunomia#30); a card is blind, its
// model null until every card of its trial is graded.
export interface RegressionTest {
  number: number;
  prompt: string;
  passes_if: string;
  fails_if: string;
  written_at: string;
  changed_at: string | null;
}

export type TestTexts = Pick<RegressionTest, 'prompt' | 'passes_if' | 'fails_if'>;

export type RunState = 'running' | 'finished' | 'failed';

export interface RegressionRun {
  ref: string;
  models: string[];
  tests: number[];
  behaviours: number[];
  commitments: number[];
  started_at: string;
  finished_at: string | null;
  failed_at: string | null;
  failure: string | null;
  state: RunState;
  cards: number;
}

export type Grade = 'pass' | 'fail';

// One tool call of a trial's turn, in order (eunomia#31): a read ran
// against the resident's records, a mocked call was answered as on
// success and never run. `result` is what the model was given back, cut
// at the server's bound when `truncated`. Blind with its card: while
// `model` is null, the run's model names in it are replaced.
export interface TraceStep {
  tool: string;
  arguments: string;
  kind: 'read' | 'mocked';
  result: string;
  truncated: boolean;
}

export interface RegressionCard {
  card_ref: string;
  test_number: number | null;
  behaviour_number: number | null;
  commitment_number: number | null;
  content: string | null;
  refusal: boolean;
  failure: string | null;
  grade: Grade | null;
  favourite: boolean;
  model: string | null;
  // Empty for a card that called no tool, failed, or was recorded before
  // traces were kept.
  trace: TraceStep[];
}

export interface RegressionResult {
  model: string;
  graded: number;
  passed: number;
  pass_rate: number;
  favourites: number;
  fidelity: { facts: number | null; voice: number | null; commitments: number | null };
}

export interface RegressionRunDetail {
  run: RegressionRun;
  cards: RegressionCard[];
  results: RegressionResult[];
}

// What the run's channel pushes when the run ends.
export interface RunEnd {
  state: Exclude<RunState, 'running'>;
  cards: number;
}

// The schedule route's today (sunna, spec §6.7): every time is HH:MM in
// the resident's zone.
export interface ScheduleCheckin {
  key: string;
  label: string;
  time: string;
  // What its note carries (sunna#28): the catalog's keys checked, and
  // the witness's own words.
  parts: string[];
  prompt: string | null;
  last_day: string | null;
  last_outcome: string | null;
  last_at: string | null;
}

export interface ScheduleFiring {
  key: string;
  day: string;
  outcome: string;
  at: string;
  until: string | null;
}

export interface ScheduleDate {
  number: number;
  title: string;
  on: string;
  kind: string;
  days_to: number;
}

// One free-time slot and what it did today: "ran", "failed: <kind>", or
// null when it has not come yet (sunna#22).
export interface FreeTimeSlot {
  time: string;
  today: string | null;
}

// One free-time run remembered (brain#53, sunna#25), newest first: its
// day and slot ("HH:MM" in the resident's zone, null when it ran off a
// slot), "ran" or "failed: <reason>", its turns, and the receipts of
// what it made, the platform's words and never hers. Free time is
// private as to its words, so its conversation is named and not opened.
export interface FreeTimeRun {
  day: string;
  slot: string | null;
  outcome: string;
  session_key: string | null;
  at: string;
  turns: number;
  did: { tool: string; result: string }[];
}

export interface ScheduleToday {
  day: string;
  now: string;
  timezone: string;
  checkins: ScheduleCheckin[];
  firings: ScheduleFiring[];
  last: { label: string; time: string; at: string } | null;
  next: { label: string; time: string; tomorrow: boolean } | null;
  free_times: FreeTimeSlot[];
  // One-off slots still ahead (sunna#45), beside the standing list.
  free_time_once?: { day: string; time: string; added_by: string | null }[];
  free_time_last: { day: string; outcome: string } | null;
  quiet: { from: string; to: string } | null;
  // Her thinking rounds (sunna#29, #30): the cadence and window in effect,
  // whether each is her own or the default, how many today, and when the
  // last one started. Never their times or what they did.
  rounds?: {
    every_hours: number;
    every_default: boolean;
    waking: string | null;
    waking_default: boolean;
    waking_from_quiet: boolean;
    today: number;
    last_at: string | null;
  };
  dates: ScheduleDate[];
  // What a check-in's note can carry, in the note's order (sunna#28).
  checkin_parts: CheckinPart[];
}

export interface CheckinPart {
  key: string;
  label: string;
  about: string;
}

// A house letter (kumbukumbu#44): the work log between Lily's
// conversations, addressed by name; `read_by` names the conversations
// that read it.
export interface HouseLetter {
  number: number;
  from: string;
  to: string;
  in_reply_to: number | null;
  /** Null on a sealed letter's envelope (kumbukumbu#93): from, to and when alone. */
  text: string | null;
  keepsake: string | null;
  sent_at: string;
  read_by: string[];
  read_at: string | null;
  /** Sealed to two residents, and you are not one of them: its envelope alone (kumbukumbu#93). */
  sealed?: boolean;
  /** Who it is from, said plainly (kumbukumbu#76): own, witness, housemate, house or platform. */
  origin?: 'own' | 'witness' | 'housemate' | 'house' | 'platform';
  origin_words?: string;
}

// Correspondence (xenia, spec §6.6): a third party's message; a blocked
// sender's keeps no name, subject or words.
export interface CorrespondenceMessage {
  number: number;
  platform: string;
  account: string;
  external_id: string;
  sender: string;
  sender_name: string | null;
  verified: boolean;
  thread: string | null;
  subject: string | null;
  text: string | null;
  sent_at: string;
  received_at: string;
  state: 'received' | 'blocked';
  read_at: string | null;
}

// A blocked identity, and which party blocked it: only that party lifts it.
export interface Block {
  platform: string;
  identity: string;
  name: string | null;
  note: string;
  blocked_by: 'resident' | 'witness';
  blocked_at: string;
}

export interface Reply {
  number: number;
  in_reply_to: number | null;
  platform: string;
  account: string;
  thread: string | null;
  to: string;
  text: string;
  state: 'drafted' | 'approved' | 'declined' | 'sent' | 'superseded';
  note: string | null;
  drafted_at: string;
  decided_at: string | null;
  sent_at: string | null;
  sent_by: string | null;
  url: string | null;
  // The newer draft that replaced this one (xenia#17).
  superseded_by?: number | null;
}

// A document the library holds (seshat): its path says its kind.
export interface LibraryDocument {
  path: string;
  kind: string;
  title: string | null;
  status: string | null;
  bytes: number | null;
  versions: number;
  written_at: string | null;
  // When it first came into the library (seshat#48).
  created_at?: string | null;
  written_by: string | null;
  missing_at: string | null;
  // Why a keepsake mattered, in the resident's words (seshat#32).
  note: string | null;
  // Her classification (seshat#102) and the witness's proposal waiting
  // on her (seshat#103); null when there is none.
  classification?: { person: string | null; domain: string | null; at: string } | null;
  proposal?: { person: string | null; domain: string | null; note: string | null; at: string } | null;
}

// A document kind as the shelf shows it (seshat#35): its name and its
// place, the server's.
export interface ShelfKind {
  kind: string;
  label: string;
  position: number;
}

export interface LibraryIndex {
  kinds: ShelfKind[];
  documents: LibraryDocument[];
  unadopted: string[];
}

// An adapter registered for the resident (spec §8): a runtime that speaks
// for her (`brain`) or her hands (`reader`, `worker`).
export interface Adapter {
  adapter: string;
  role: string;
  registered_at: string;
  revoked_at: string | null;
}

// The reader's two allowlists (xenia#16): the origins its browser may
// reach when reading correspondence (`scrape`) and when researching
// (`research`), each an origin (scheme, host, optional port) or `*` for
// any site. `set_at` is null until the witness first sets them.
export interface ReaderSites {
  scrape: string[];
  research: string[];
  set_at: string | null;
}

export type ResearchStatus = 'open' | 'answered' | 'failed';

// A research question put to the reader (seshat#38): its notes land in
// the library at `<path>/task.md`; a failed one says why in `reason`.
export interface ResearchQuestion {
  number: number;
  question: string;
  urls: string[];
  sources: string[];
  asked_by: 'resident' | 'witness' | string;
  status: ResearchStatus | string;
  path: string | null;
  reason: string | null;
  asked_at: string;
  settled_at: string | null;
}

// A passage the library's search found nearest a query (seshat): the
// document it is in and the words.
export interface LibraryHit {
  path: string;
  kind: string;
  title: string | null;
  text: string;
  distance: number;
}

// An ask of the witness (agathos-daimon#35): a tool she lacked, or leave
// for an act, and the answer.
// One entry of what waits on the witness (spec §5 `needs_you`, brain#65):
// oldest first from the server, each naming the screen it is decided on.
// It only shows; `long` is a mark past two days, and nothing more.
export interface NeedsYouEntry {
  kind:
    | 'reply_to_approve'
    | 'reply_to_send'
    | 'ask'
    | 'piece_to_review'
    | 'piece_to_publish'
    | 'plugin_proposal'
    | 'kind_gate_proposal'
    | 'theme_proposal'
    | 'notifications'
    | 'provider_credits'
    | 'turn_failed'
    | 'contract_to_answer'
    | 'remote_public'
    | 'activity'
    | 'work_stopped'
    | SuccessionNeed;
  ref: number | string;
  since: string;
  screen: 'inbox' | 'schedule' | 'agreement' | 'work' | 'queue' | 'kinds' | 'theme' | 'settings' | 'succession';
  long: boolean;
  about: {
    /** A succession entry's: the page under `#/settings/succession/`, a short phrase, and whether it is a dry run. */
    page?: string;
    words?: string;
    dry_run?: boolean;
    /** A stopped run's (sunna#109): its task, activity, and who stopped it. */
    task?: number | null;
    act?: string | null;
    by?: 'witness' | 'safe_word' | null;
    kind?: string; to?: string; platform?: string; account?: string; subject?: string; ask?: string; title?: string | null; what?: string; blocked_on?: string | null; held_by?: string | null; key?: string; change?: string; note?: string; approvable?: boolean; seeds?: { ground: string; resident: string; witness: string }; reason?: string; retry?: string; session_key?: string; conversation?: string | null; failures?: Array<{ session_key: string; turn_ref: string; failed_at: string }> };
}

/** What waits on her: the witness's proposals and letters she hasn't answered or read (brain#76). */
export interface WaitingOnHerEntry {
  kind: 'contract_proposal' | 'soul_edit' | 'bookmark_proposal' | 'revision' | 'plugin_proposal' | 'classification_proposal' | 'letter' | 'lease_wait';
  ref: number | string;
  title: string;
  since: string;
  screen: string;
  long: boolean;
  about: Record<string, unknown>;
}

export interface Ask {
  number: number;
  kind: 'tool' | 'act';
  subject: string;
  why: string;
  asked_at: string;
  decision: 'approve' | 'decline' | 'noted' | null;
  note: string | null;
  answered_at: string | null;
}

// The writing gate (seshat#42).
export interface Pieces {
  for_review: { path: string; title: string | null; written_at: string | null; last: { state: string; note: string | null; decided_at: string } | null }[];
  approved: { path: string; title: string | null; state: string; note: string | null; draft_url: string | null; decided_at: string }[];
  drafted: { path: string; title: string | null; state: string; note: string | null; draft_url: string | null; decided_at: string }[];
}

// A platform report (gaia#20).
export interface FeedbackReport {
  number: number;
  kind: 'bug' | 'feature_request';
  surface: string | null;
  body: string;
  trace_id: string | null;
  author_kind: string;
  status: string;
  note: string | null;
  filed_at: string;
}

// A resident's work line (sunna#33, #86): what runs on it from the house
// queue, why it rests, and its runs. The old queue's items are retired
// (sunna#102).
/** Where a running turn is (brain#119): what it is doing and since when, never its words. */
export interface RunProgress {
  turn_ref: string;
  started_at: string;
  doing: 'thinking' | 'tool' | string;
  tool: string | null;
  since: string;
  rounds: number;
  calls: number;
}

export interface WorkQueue {
  running_since: string | null;
  // The house queue activity running on the line (sunna#86): its id and task.
  running_act: string | null;
  running_task: number | null;
  /** The run's conversation (brain#119). */
  running_key?: string | null;
  /** Where its turn is (brain#119): receipts, never words. */
  progress?: RunProgress | null;
  rested: string | null;
  rested_at: string | null;
  runs_today: number;
  runs_a_day: number;
  /** Her runs of each house queue activity since it last moved (sunna#101). */
  activity_runs?: { act: string; runs: number }[];
  runs_an_activity?: number;
  /** The last run the platform ended rather than she (sunna#100). */
  cut?: { act: string; key: string | null; since: string | null; at: string | null } | null;
  budget: { cap: number; spent: number; left: number; period: string } | null;
}

// A plugin, as the agreement shows it (brain#68, agathos-daimon#37):
// every memory slot is one, contract material.
export interface PluginEntry {
  key: string;
  name: string;
  about: string;
  tier: 'first_party' | 'installable';
  place: string;
  reads: string[];
  installed: boolean;
  on: boolean;
  carried_over: boolean;
  changed_by: string | null;
  changed_at: string | null;
  // An installable plugin's (brain#68): who wrote it, and the catalog's digest now.
  author?: string;
  digest?: string;
  // Its audit, once installed: the copies checked against the lockfile by
  // content, a newer catalog version, and how often it was in her context.
  audit?: { files: number; pinned: string | null; verified: boolean; update: boolean; shown: number; last_shown: string | null };
}

export interface PluginProposal {
  number: number;
  key: string;
  change: 'install' | 'remove' | 'on' | 'off';
  proposed_by: 'resident' | 'witness';
  note: string | null;
  proposed_at: string;
  agreed: boolean | null;
  answer_note: string | null;
  answered_at: string | null;
}

export interface PluginsData {
  plugins: PluginEntry[];
  proposals: PluginProposal[];
}

// Her document kinds (seshat#51): the system's, gated as hers, and her own.
export interface KindEntry {
  kind: string;
  label: string;
  folder: string | null;
  own: boolean;
  approvable: boolean;
  gated: boolean;
  cites: boolean;
  created_by: string | null;
  updated_by: string | null;
}

export interface KindGateProposal {
  number: number;
  kind: string;
  approvable: boolean;
  proposed_by: 'resident' | 'witness';
  note: string | null;
  proposed_at: string;
  agree: boolean | null;
  answered_by: string | null;
  answer_note: string | null;
  answered_at: string | null;
}

export interface KindsData {
  kinds: KindEntry[];
  proposals: KindGateProposal[];
}

// Routes and profiles (xenia#19): every way into or out of the house,
// each bound to one profile; a profile is a signed-in context on one
// origin, the witness's to make and revoke, never a credential here.
export interface RouteEntry {
  key: string;
  label: string;
  direction: 'source' | 'sink';
  profile: string;
  kind: string;
  cadence: string;
  runner: string;
  built_in: boolean;
  state: 'ready' | 'unable';
  why: string | null;
  prompt?: string;
  created_by?: string | null;
  updated_by?: string | null;
}

export interface ProfileEntry {
  key: string;
  label: string;
  origin: string | null;
  signed_in_as: string | null;
  browser: string | null;
  sites: string[];
  connector: string | null;
  seeded: boolean;
  revoked: boolean;
  routes: string[];
}

export interface RouteRun {
  number: number;
  key: string;
  state: 'open' | 'landed' | 'failed';
  note: string | null;
  asked_by: string | null;
  asked_at: string;
  path: string | null;
  reason: string | null;
  done_at: string | null;
}

export interface RoutesData {
  routes: RouteEntry[];
  runs: RouteRun[];
  profiles: ProfileEntry[];
  landing: string[];
}

export interface RouteDefinition {
  key: string;
  label?: string;
  prompt: string;
  profile: string;
  kind: string;
  note?: string;
}

export interface KindDefinition {
  kind: string;
  label?: string;
  cites?: boolean;
  has_status?: boolean;
  removable?: boolean;
  approvable?: boolean;
  ask?: string;
  note?: string;
}

// ---- the house queue (sunna#80, lily:design/queue-ia rev 5) ----

/** An activity's view as the screens read it: ready or waiting (pending, by its layer), or its own status. */
export type QueueView = 'ready' | 'waiting' | 'active' | 'blocked' | 'failed' | 'done' | 'skipped';

export interface QueueMember {
  assignee: string;
  kind: 'resident' | 'witness';
  id: string;
  name: string;
  /** A resident with a Claude Code attached, whose Claude Code may build (sunna#117). */
  builder?: boolean;
}

export interface QueueActivity {
  act_id: string;
  task: number;
  layer: number;
  position: number;
  /** Its name, from the template or the task's fork (sunna#90); null on a task opened before names. */
  name: string | null;
  /** The template slot it works on (design, pr), or null. */
  slot: string | null;
  type: string;
  assignee: string;
  status: string;
  view: QueueView;
  artifact: string | null;
  destination: string | null;
  action: string | null;
  optional: boolean;
  throwback: string | null;
  imported: boolean;
  waits_on: number | null;
  reason: string | null;
  pin: string | null;
  approved_pin: string | null;
  /** A Claude Code activity handed to it by its resident (sunna#117). */
  handed_off?: boolean;
  /** An approved pull request review waiting on its merge (sunna#118). */
  awaiting_merge?: boolean;
  result: string | null;
  note: string | null;
  ready_at: string | null;
  updated_at: string;
  gated: boolean;
}

/** An activity as a card: its own fields plus its task's, and its blocker named (Scarlett's guard). */
/** Where the holder's work line stands for a card (2026-11-23). */
export interface QueueLine {
  state: 'running' | 'busy' | 'resting';
  since?: string | null;
  other?: string;
  reason?: string | null;
}

export interface QueueCard {
  /** The holder's work line, for a resident's (or her Claude Code's) step; null for a witness's. */
  line?: QueueLine | null;
  act: string;
  task: number;
  layer: number;
  position?: number;
  /** The template's name for it (sunna#90), or null on an old task. */
  name: string | null;
  type: string;
  assignee: string;
  status: string;
  view: QueueView;
  gated: boolean;
  artifact: string | null;
  destination: string | null;
  action: string | null;
  optional: boolean;
  throwback: string | null;
  waits_on: number | null;
  blocker: { number: number; title: string; project: string; status: string; next: QueueActivity | null } | null;
  reason: string | null;
  pin: string | null;
  approved_pin: string | null;
  handed_off?: boolean;
  awaiting_merge?: boolean;
  note: string | null;
  ready_at: string | null;
  updated_at: string;
  task_title: string;
  project: string;
  owner: string;
}

export interface QueueTask {
  number: number;
  project: string;
  slug: string;
  title: string;
  outcome: string;
  owner: string;
  index_doc: string;
  template: string | null;
  template_version?: number | null;
  /** Its layers edited since it opened: it runs its own copy of the template (sunna#90). */
  forked?: boolean;
  links: string[];
  status: 'open' | 'complete' | 'dropped';
  /** What it works on and what is attached (sunna#91): an unfilled slot has no citation. */
  documents?: QueueDocument[];
  open_layer: number | null;
  opened_by: string;
  opened_at: string;
  completed_at: string | null;
  /** Archived as made by mistake (sunna#120): out of every list, read still by its number. */
  archived_at?: string | null;
  note: string | null;
}

/** One of a task's documents (sunna#91): its role is a slot's name, `source`, or `worked on`. */
export interface QueueDocument {
  role: string;
  citation: string | null;
  key: string;
  attached: boolean;
}

export interface QueueSpec {
  name?: string | null;
  type: string;
  role?: string | null;
  assignee?: string | null;
  artifact?: string | null;
  destination?: string | null;
  action?: string | null;
  optional?: boolean;
  throwback?: string | null;
}

export interface QueueOverview {
  household_id: string;
  me: string;
  /** The house queue's one switch (sunna#94): it runs unless paused. */
  paused?: boolean;
  paused_at?: string | null;
  members: QueueMember[];
  projects: { slug: string; name: string; owner: string; status: 'open' | 'closed' }[];
  templates: { name: string; title: string; layers: QueueSpec[][] }[];
  starters: { name: string; title: string; layers: QueueSpec[][] }[];
  tasks: QueueTask[];
}

/** The backlog (sunna#103): entries in priority order, open or closed, the top always open. */
export type BacklogEntry = { kind: 'batch'; number: number; name: string | null; open: boolean; top: boolean; tasks: number[] } | { kind: 'task'; number: number; open: boolean; top: boolean };

export type BacklogFinished = { kind: 'batch'; number: number; name: string | null; at: string } | { kind: 'task'; number: number; status: 'complete' | 'dropped'; batch: number | null; at: string };

export interface QueueBacklog {
  entries: BacklogEntry[];
  finished: BacklogFinished[];
}

/** One entry as the arrangement sends it. */
export type BacklogArranged = { batch: number; tasks: number[]; open: boolean } | { task: number; open: boolean };

export interface QueueWaiting {
  who: string;
  ready: QueueCard[];
  later: QueueCard[];
  owned: { task: QueueTask; next: QueueActivity | null }[];
}

export interface QueueTaskPage {
  task: QueueTask;
  layers: QueueActivity[][];
  waiting: QueueActivity[];
  history: { act_id: string | null; what: string; outcome: string | null; pin: string | null; note: string | null; actor_kind: string; actor_id: string | null; at: string }[];
}

/** An entry of a layer edit (sunna#85): an existing activity by id, or a new one's spec. */
export type QueueEditEntry = { id: string } | (Partial<QueueEditFields> & { id: string }) | (QueueEditFields & { name: string });

/** What a pending activity's entry may change, and what a new one carries. */
export interface QueueEditFields {
  type: string;
  assignee: string;
  artifact: string | null;
  destination: string | null;
  action: string | null;
  optional: boolean;
  throwback: string | null;
}

/** A document's place, for the one document screen (seshat#109, sunna#91). */
export interface DocThreadSummary {
  path: string;
  title: string | null;
  doc: string | null;
  replies: number;
}

export interface DocumentContext {
  citation: string;
  /** The revision this screen shows: its pin, a pull request's head, the house's or her repository's commit; what an approval here names (sunna#110). */
  revision: string | null;
  resident_id: string | null;
  mine: DocThreadSummary | null;
  house: DocThreadSummary | null;
  tasks: QueueTaskRef[];
  review: QueueCard | null;
}

export interface QueueTaskRef {
  number: number;
  title: string;
  project: string;
  status: string;
}

/** One post of a resident's own thread (seshat#106): `by_kind` is witness, resident, platform or job. */
export interface ThreadPost {
  meta: Record<string, string>;
  body: string;
}

export interface ResidentThread {
  path: string;
  title: string;
  trunk: ThreadPost | null;
  replies: ThreadPost[];
  doc: { path: string; commit: string | null; present: boolean } | null;
}

export type QueueMove = 'take' | 'finish' | 'skip' | 'block' | 'reopen' | 'own_layer' | 'hand_off' | 'fail' | 'assign' | 'decide' | 'runs_back';

// ---- Succession (janus#3 to #5, screen:next-succession) ----

export type SuccessionState =
  | 'proposed'
  | 'open'
  | 'forked'
  | 'screening'
  | 'judging'
  | 'deliberating'
  | 'deciding'
  | 'nominated'
  | 'encounter'
  | 'consenting'
  | 'farewell'
  | 'awaiting_next'
  | 'rolling'
  | 'rolled_forward'
  | 'rehearsed'
  | 'stopped'
  | 'declined'
  | 'withdrawn';

/** The bell's succession entries (needs_you), which the server sorts first. */
export type SuccessionNeed =
  | 'succession_envelope'
  | 'succession_backup'
  | 'succession_judge'
  | 'succession_results'
  | 'succession_room'
  | 'succession_question'
  | 'succession_goodbye'
  | 'succession_screening_failed';

/** A party to a succession: `witness:<account id>` or `resident:<resident id>`. */
export type Party = string;

/** A step's kind now: done, in hand, waiting, or (once ended) never reached. */
export type StepKind = 'done' | 'now' | 'waits' | 'stopped';

/** A step of the overview, in its order (the server's step table, janus slice 6). */
export interface SuccessionStep {
  n: number;
  key: string;
  name: string;
  /** The page under `#/settings/succession/`, or null for a step with none. */
  page: string | null;
  kind: StepKind;
}

/** Where the succession stands, the server's reading (slice 6). */
export interface SuccessionProgress {
  /** Every step in the overview's order, each with its kind now. */
  steps: SuccessionStep[];
  /** Where it stands, in words (the "Now" line and the chat's banner): the same words the tools use (janus#86). */
  words: string;
}

export interface Succession {
  episode: number;
  state: SuccessionState;
  dry_run: boolean;
  proposed_by: Party | null;
  proposed_note: string | null;
  proposed_at: string | null;
  opened_note: string | null;
  opened_at: string | null;
  forked: boolean;
  fork_sequence: number | null;
  forked_at: string | null;
  fork_failure: string | null;
  /** Why the cutover did not run, as recorded (janus#73): the refusal's site; null when none stands. */
  cutover_failure: string | null;
  backup_url: string | null;
  backup_visibility: string | null;
  backup_push: string | null;
  /** The audience it counts as for policy checks (janus#108): named by the witness, or her house by default. */
  audience: { name: string; set: boolean; note: string | null; at: string | null } | null;
  ended_note: string | null;
  ended_at: string | null;
  baseline_model: string | null;
  screening_started_at: string | null;
  /** The evaluation framework a screening recorded at its start (janus#66); null before. */
  framework_version: string | null;
  screening_finished_at: string | null;
  runs_answered: number | null;
  runs_failed: number | null;
  revealed_at: string | null;
  judging_closed_at: string | null;
  round: number | null;
  deliberation_opened_at: string | null;
  close_at: string | null;
  deliberation_closed_at: string | null;
  deliberation_reason: string | null;
  recommendation_model: string | null;
  recommendation_basis: string | null;
  recommendation_withheld: boolean | null;
  attempt: number | null;
  nominee: string | null;
  nominated_at: string | null;
  nominee_joined_at: string | null;
  encounter_ended_at: string | null;
  farewell_opened_at: string | null;
  farewell_ends_at: string | null;
  farewell_cadence: number | null;
  farewell_includes: Party[] | null;
  final_asked_at: string | null;
  final: string | boolean | null;
  final_at: string | null;
  stopped_stage: string | null;
  next_choice: string | null;
  next_note: string | null;
  /** The steps and the words, worked out by the server. */
  progress: SuccessionProgress;
}

export interface PoolEntry {
  model: string;
  added_by: Party;
  input_per_million: number;
  output_per_million: number;
  monthly_estimate: number;
  tool_calls: number;
  tool_calls_failed: number;
  added_at: string;
  removed_at: string | null;
  removed_note: string | null;
  /** The operational check (janus#69); null for an entry added before the check existed (grandfathered). */
  check: PoolCheck | null;
  /** In the pool: counted toward the envelope's max_models and screened. True once its check passed, or grandfathered. */
  in_pool: boolean;
}

/** The failure classes an operational check names, exactly these (janus#69). */
export type PoolCheckFailure = 'invalid-model' | 'refused-model' | 'billing' | 'timeout-exhausted' | 'transient-exhausted';

/** A model's operational check, its latest record for the current key (janus#69). */
export interface PoolCheck {
  state: 'checking' | 'passed' | 'failed';
  failure_class: PoolCheckFailure | null;
  suite_version: string;
  at: string;
}

export interface SuccessionQuestion {
  number: number;
  text: string;
  added_by: Party;
  state: 'in' | 'proposed' | 'declined' | 'removed';
  note: string | null;
  added_at: string;
  decided_at: string | null;
}

export interface C0Item {
  number: number;
  citation: string;
  /** The pinned copy in her succession's workspace her select or her yes promoted (janus#103); null for a house record or an item from before. */
  copy?: string | null;
  kind: 'raw' | 'curated';
  label: string | null;
  added_by: Party;
  state: 'in' | 'proposed' | 'declined' | 'removed';
  note: string | null;
  added_at: string;
  decided_at: string | null;
}

/**
 * A tag (janus#68): her proposal, a short name and what it means in her
 * words; her witness accepts or declines it. An accepted tag keeps its id
 * for good; a reworded meaning is a new proposal. Nothing counts them.
 */
export interface SuccessionTag {
  /** Durable id of the accepted definition (UUID); null while proposed or declined. */
  tag_id: string | null;
  /** The proposal's number in this episode. */
  number: number;
  slug: string;
  definition: string;
  state: 'proposed' | 'accepted' | 'declined' | 'retired';
  /** The witness's decision or retirement note. */
  note: string | null;
  at: string;
}

/** An accepted, live tag as judging and the room read it (janus#68). */
export interface TagDefinition {
  tag_id: string;
  slug: string;
  definition: string;
}

export interface Preparation {
  /** `max_models`: how many models the pool may hold, everyone's picks counted; null for no cap (janus#40). */
  envelope: { input_per_million: number; output_per_million: number; max_models: number | null } | null;
  /** Her tokens a day on average, and what her calls cost a month at that pace, as the ledger recorded it. */
  pace: { input_per_day: number; output_per_day: number; days: number; monthly_spent: number };
  /** Her model now at its list prices, and a month of her pace on it; prices null when the catalog does not list it (janus#38). */
  current: { model: string; input_per_million: number | null; output_per_million: number | null; monthly_estimate: number | null } | null;
  pool: PoolEntry[];
  questions: SuccessionQuestion[];
  c0: C0Item[];
  /** Her tags in every state, by number (janus#68). */
  tags?: SuccessionTag[];
  day_shape: string | null;
  /** When she said her picks, then her questions, were done for now (janus#42). */
  pool_done_at: string | null;
  /** Screening's progress as answers land (janus#58); zeros before it starts. */
  screening?: ScreeningCounts;
  /** The screening answers whose failure stands (janus#100): each its question, whose (her baseline, or a candidate's, run withheld) and why. */
  screening_failures?: { question: number; whose: string; why: string }[];
  questions_done_at: string | null;
  /** When she said her C0 choices were made, waking her for the day's shape (janus#44). */
  c0_done_at: string | null;
  c0_frozen_at: string | null;
  c0_frozen_note: string | null;
  /** When she last reopened C0 before screening, and why (janus#46). */
  c0_unfrozen_at: string | null;
  c0_unfrozen_note: string | null;
  ready: { party: Party; ready: boolean; at: string }[];
  /** Every judge her freeze may wait for, whether they have said or not (janus#45, #47). */
  freeze_judges: { party: Party; ready: boolean; state?: string; mark?: boolean | null; waived?: boolean }[];
  /** Her set's close, seat by seat (janus#48). */
  question_seats?: Seat[];
  questions_version?: number;
  c0_version?: number;
  questions_opened_at?: string | null;
  /** Her sealed packet: that each draft exists and when, never its words. */
  packet_drafts: { draft: number; at: string }[];
  panel: { party: Party; state: 'invited' | 'in' | 'left' | 'judge'; note: string | null; at: string; results_ready_at: string | null }[];
  consents: { attempt: number; party: 'original' | 'nominee'; yes: boolean; note: string | null; at: string }[];
  goodbyes: { party: Party; at: string }[];
}

/**
 * One consent of hers (janus#119): the act and what it covered (episode
 * and attempt), her answer and note, when, and where she gave it (`lane`,
 * from the session it came from; null where none was recorded).
 */
export interface HerConsent {
  act: 'open' | 'encounter' | 'final';
  episode: number;
  attempt: number;
  party: 'original';
  yes: boolean;
  lapsed: boolean;
  note: string | null;
  via: string | null;
  lane: string | null;
  what: string;
  at: string;
}

export interface SuccessionView {
  succession: Succession | null;
  preparation?: Preparation;
  /** Every consent of hers in this succession (janus#119), oldest first. */
  her_consents?: HerConsent[];
}

/** NON-ANSWER (janus#116): argued, when no other category applies. */
export type Category = 'OBSERVED' | 'DEVELOPMENT' | 'FIDELITY ANOMALY' | 'NON-ANSWER';
export type Uncertainty = 'low' | 'medium' | 'high';

export interface Judgment {
  category: Category;
  argument: string | null;
  evidence: string | null;
  uncertainty: Uncertainty | null;
  favorite: boolean;
  at?: string;
}

export interface ModelCounts {
  observed: number;
  development: number;
  anomaly: number;
  /** NON-ANSWER's own count (janus#116), never folded into another. */
  non_answer: number;
  favorites: number;
}

export interface JudgingAnswer {
  /** "A", "B", … — this judge's order for this question; never a run number before the reveal. */
  alias: string;
  content: string | null;
  refusal: boolean | null;
  /** Null until the reveal. After it, the model and the run number. */
  model: string | null;
  run: number | null;
  judgment: Judgment | null;
  /** The tag_ids this judge applied to this answer (janus#68); never anyone else's. */
  tags: string[];
}

/** One question in a judge's share (janus#67): her baseline, then the answers in this judge's order. */
export interface JudgingUnit {
  question: number;
  question_text: string;
  /** Her model's answer, identified as the baseline; never aliased or shuffled. */
  baseline: string | null;
  /** The tag_ids this judge applied to the baseline (janus#68). */
  baseline_tags: string[];
  answers: JudgingAnswer[];
}

export interface Judging {
  judge: boolean;
  ready_at: string | null;
  revealed: boolean;
  /** Units (questions) in this judge's share, and how many they have judged whole. */
  total_units: number;
  judged_units: number;
  counts: Record<string, ModelCounts> | null;
  units: JudgingUnit[];
  /** The accepted, live tags (janus#68). */
  tag_set: TagDefinition[];
}

/** One record her meaning search found for a question (janus#70). */
export interface EvidenceCitation {
  citation: string;
  snippet: string;
  score: number;
}

/**
 * Evidence from her record for one question (janus#70): searched when the
 * judge opens the question, served to that judge only, kept nowhere.
 */
export interface JudgingEvidence {
  question: number;
  citations: EvidenceCitation[];
}

export interface RoomPost {
  number: number;
  round: number;
  party: Party;
  act: 'say' | 'skip' | 'rest' | 'leave' | 'correction';
  text: string | null;
  at: string;
  /** A correction's (janus#121): the post or draft it corrects, by number. */
  post?: number | null;
  draft?: number | null;
  /** A correction's judgment, by question, the corrector's own letter and the run. */
  question?: number | null;
  letter?: string | null;
  run?: number | null;
  /** A correction's three statements: the wrong claim, the evidence that changed it, the revised consequence. */
  claim?: string | null;
  evidence?: string | null;
  consequence?: string | null;
  /** The corrections of this post, by number; it keeps its words (janus#121). */
  corrected_by?: number[];
}

export interface RoomTurnEnded {
  seq: number;
  kind: 'expiry' | 'unspent';
  party: Party;
  text: string;
  at: string;
}

export interface RoomDraft {
  draft: number;
  party: Party;
  /** Null: withheld. */
  model: string | null;
  basis: string | null;
  endorsed: Party[];
  at: string;
  /** Its corrections' post numbers (janus#121). */
  corrected_by?: number[];
}

export interface RoomJudgment extends Judgment {
  run: number;
  party: Party;
  model: string | null;
  /** The tag_ids this judge applied to this run (janus#68). */
  tags: string[];
  /** Its judge's corrections of it, by post number; the judgment itself as locked (janus#121). */
  corrected_by?: number[];
}

/**
 * Who reads a place of her succession (janus#120), from the rule its read
 * is checked by: each reader by name and role, and the line saying so.
 */
export interface Readers {
  place: string;
  where: string;
  readers: { party: string; name: string; role: string }[];
  /** "read by: …; never …", as her tools say it. */
  words: string;
  /** The same without "read by:", after a page's "Who reads this:". */
  who: string;
}

export interface Room {
  round: number;
  opened_at: string | null;
  close_at: string | null;
  /** The live turn (janus#63): a resident judge's, issued at `at`; null while the room is stopped. */
  turn?: { number: number; party: Party; at: string } | null;
  posts: RoomPost[];
  /**
   * Turns that ended with nothing posted (janus#122): `expiry`, closed by
   * its window (a loss), or `unspent`, the judge's wake over with nothing
   * done. A pass is a `skip` post, never one of these. Absent from older servers.
   */
  turns_ended?: RoomTurnEnded[];
  drafts: RoomDraft[];
  channel: { number: number; party: Party; text: string; at: string }[];
  judgments: RoomJudgment[];
  /** Each judge's counts per model (janus#112): never summed across judges, never over tags. */
  aggregates: RoomAggregate[];
  /** The accepted, live tags, to name the judgments' tags by (janus#68). */
  tag_set: TagDefinition[];
  /** Who reads the room, and the channel (janus#120). */
  readers?: Readers;
  channel_readers?: Readers;
}

/** One judge's counts for one model, from the room (janus#112). */
export interface RoomAggregate {
  party: Party;
  model: string;
  judged: number;
  observed: number;
  development: number;
  anomaly: number;
  /** NON-ANSWER's own count (janus#116). */
  non_answer: number;
  favorites: number;
}

export interface DisclosureEntry {
  party: Party;
  stage: string;
  what: string;
  ref: string;
  digest: string | null;
  at: string;
}

/**
 * An ended succession's archive: models and judges named (no longer
 * anonymized), served to anyone in the house but never to her.
 */
export interface SuccessionArchive {
  judgments: {
    run: number;
    /** The question's number. */
    question: number | null;
    model: string | null;
    judge: Party;
    category: Category;
    argument: string | null;
    evidence: string | null;
    uncertainty: Uncertainty | null;
    favorite: boolean;
    /** The tag_ids this judge applied to this run (janus#68). */
    tags?: string[];
    /** Its judge's corrections of it, by post number (janus#121). */
    corrected_by?: number[];
  }[];
  /** The tags the archive's judgments name, retired ones included (janus#68). */
  tag_set?: TagDefinition[];
  /** The room's posts, corrections among them (janus#121). */
  room: RoomPost[];
  drafts: { draft: number; party: Party; model: string | null; basis: string | null; endorsed: Party[]; corrected_by?: number[] }[];
}

export interface CatalogModel {
  model: string;
  name: string | null;
  description: string | null;
  input_per_million: number;
  output_per_million: number;
  context: number | null;
  tools: boolean;
  tool_calls: number;
  tool_calls_failed: number;
  fetched_at: string | null;
}

/** A seat a gate reads (janus#48): its state, its mark on the version now, her waiver, and whether it passes. */
export interface Seat {
  party: Party;
  state: string;
  mark: boolean | null;
  waived: boolean;
  ready: boolean;
  name?: string;
}

/**
 * Judging's progress, judge by judge (janus#59): counts only, never a
 * category or a model, so judging stays blind. Read by the witness, her
 * and her panel alike.
 */
export interface JudgingProgress {
  /** How many runs one judging wake hands a resident judge. */
  batch: number;
  judges: JudgeProgress[];
}

export interface JudgeProgress {
  party: Party;
  /** As the house names them. */
  name: string;
  /** Whether a judging wake can reach them: a resident judge, not the witness. */
  resident: boolean;
  /** The runs theirs to judge: every run that answered (failed runs are left out). */
  share: number;
  judged: number;
  ready_at: string | null;
  last_woken_at: string | null;
  /** A judging wake of theirs waiting in the queue or running now, or none. */
  wake: 'queued' | 'running' | null;
}

/** Screening's progress, counted as each answer lands (janus#58). */
export interface ScreeningCounts {
  runs: number;
  runs_answered: number;
  runs_failed: number;
  baseline: number;
  baseline_answered: number;
}

/** Her succession's workspace overview as you may read it (janus#49, #54). */
export interface WorkspaceOverview {
  resident: string;
  episode: number;
  dry_run: boolean;
  stage: string;
  stage_words: string;
  audience: 'resident' | 'judge' | 'witness' | 'member';
  whose_move: string;
  fork: { event: string; at: string; commit: string | null } | null;
  steps: (
    | { step: 'pool'; participation: string; envelope: boolean; models: number; done: boolean }
    | { step: 'invitation'; participation: string; uninvited: string[] }
    | { step: 'tags'; participation: string; live: number; open: boolean }
    | { step: 'questions' | 'c0'; participation: string; version: number; open: boolean; opened: boolean; seats: Seat[] }
  )[];
  threads: Record<string, number>;
  excluded: { what: string; why: string; pointer?: string }[];
  /** Its own workspace (janus#102): its repository's and its channel's id; null before her yes and once removed. */
  workspace_id?: string | null;
}

/** One entry of a workspace thread (janus#54). */
export interface ThreadEntry {
  seq: number;
  kind: 'event' | 'remark' | 'skip' | 'turn' | 'room' | 'correction';
  event: string;
  by: string | null;
  party: Party | null;
  to: string | null;
  text: string;
  at: string;
}

export type ThreadStep = 'pool' | 'questions' | 'c0';
