import type { ReachRecord, RetrievalPatterns } from './retrievalPatterns';
import type { Gift } from '../next/onboarding/gift';
import type {
  CatalogModel,
  CitationFollow,
  HouseholdReach,
  Category,
  DisclosureEntry,
  Judging,
  JudgingEvidence,
  JudgingProgress,
  Room,
  SuccessionArchive,
  SuccessionView,
  Uncertainty,
  Adapter,
  DocumentContext,
  QueueCard,
  ReviewEntry,
  QueueEditEntry,
  QueueTaskRef,
  ResidentThread,
  QueueMove,
  QueueOverview,
  QueueBacklog,
  QueueArranged,
  QueueSortPreview,
  BacklogArranged,
  QueueSpec,
  QueueTaskPage,
  GateAct,
  GateSheet,
  ActivityPluginListed,
  TemplateSchedules,
  ScheduleBody,
  QueueTask,
  QueueQuestionListed,
  QueueQuestionsFilter,
  QueueAsk,
  QueueResetBody,
  QueueRecords,
  QueueWaiting,
  WorkThreads,
  TaskRounds,
  TaskSessions,
  Ask,
  WorkLine,
  NeedsYouEntry,
  ScheduleDate,
  WaitingOnHerEntry,
  PluginProposal,
  PluginsData,
  KindDefinition,
  KindsData,
  RouteDefinition,
  RoutesData,
  FeedbackReport,
  TriagedReport,
  TriageCandidate,
  Pieces,
  ApiError,
  Bookmark,
  ContextPreview,
  Block,
  CorrespondenceMessage,
  FreeTimeRun,
  Grade,
  HouseLetter,
  IndexNow,
  LibraryHit,
  LibraryDocument,
  Message,
  LibraryIndex,
  Injection,
  TraversalRuns,
  Ledger,
  ReaderSites,
  RegressionRun,
  RegressionRunDetail,
  RegressionTest,
  Reply,
  ResearchQuestion,
  ResearchStatus,
  Resident,
  ResidentRuntime,
  ResidentRuntimeSet,
  Coders,
  CodersSet,
  CoderSettingsSet,
  TrussRetried,
  RetrievalCount,
  TurnLearning,
  CutoverRecord,
  ScheduleToday,
  Session,
  Tag,
  TestTexts,
  Transcript,
  Turn,
  SendTo,
  StepEntry,
  OpsResident,
  LetterRepair,
  SnapshotRebuild,
  SnapshotVerify,
  StepThreadAnswer,
  ThreadRead,
  ThreadStep,
  Party,
  WorkspaceOverview,
  MemoryAnnotations,
  MemoryCorrection,
  MemoryFilingAnswer,
  MemoryReadback,
  MemoryReports,
  ToolCall,
  ToolCallList,
} from './types';

// The one door to the server (spec §6.15): every screen's data comes
// through here, with the session cookie and the browser's own Origin,
// which is what the Origin check reads (gaia#5).
export class RequestFailed extends Error {
  readonly status: number;
  readonly error: ApiError | null;
  /**
   * The command was recorded and the server's read copy had not caught up
   * (a `*_recorded_late` kind, conventions §8): not a failure, so it is
   * said as recorded, and sending it again would repeat it.
   */
  readonly recorded: boolean;

  constructor(status: number, error: ApiError | null) {
    const recorded = isRecordedLate(error);
    super(recorded ? `Recorded: ${error?.meaning ?? 'it was recorded'}. ${error?.remedy ?? ''}`.trim() : (error?.meaning ?? `request failed with ${status}`));
    this.status = status;
    this.error = error;
    this.recorded = recorded;
  }
}

/** Whether an error answer means recorded, its read copy late (a kind ending `_recorded_late`). */
export function isRecordedLate(error: Pick<ApiError, 'kind'> | null | undefined): boolean {
  return typeof error?.kind === 'string' && error.kind.endsWith('_recorded_late');
}

/**
 * How long a read the house page waits on (the witness, 2026-12-13: its
 * reads hung about forty seconds, until the phone's browser gave up, and
 * the page said nothing). Past it the read is a failure the page names,
 * with Reload, instead of an endless "Reading…".
 */
export const READ_TIMEOUT_MS = 20_000;

/** A read the server did not answer within its timeout: aborted here, and said as a failure. */
export class RequestTimedOut extends Error {
  readonly ms: number;

  constructor(ms: number) {
    super(`no answer in ${Math.round(ms / 1000)} seconds`);
    this.ms = ms;
  }
}

/** Why a read failed, in plain words, for the line that says so. */
export function whyFailed(error: unknown): string {
  if (error instanceof RequestTimedOut) return `the server did not answer within ${Math.round(error.ms / 1000)} seconds`;
  if (error instanceof RequestFailed) {
    if (error.recorded) return error.message;
    if (error.status >= 500) return `the server answered with an error (${error.status})`;
    return error.error?.meaning ?? `the server refused it (${error.status})`;
  }
  // fetch rejects with a TypeError when the network or the server cannot be reached.
  if (error instanceof TypeError) return 'the server could not be reached';
  return error instanceof Error ? error.message : 'something went wrong';
}

async function call<T>(method: string, path: string, body?: unknown, timeoutMs?: number): Promise<T> {
  if (timeoutMs === undefined) return send<T>(method, path, body);
  const abort = new AbortController();
  let timedOut = false;
  const timer = setTimeout(() => {
    timedOut = true;
    abort.abort();
  }, timeoutMs);
  try {
    return await send<T>(method, path, body, abort.signal);
  } catch (e) {
    if (timedOut) throw new RequestTimedOut(timeoutMs);
    throw e;
  } finally {
    clearTimeout(timer);
  }
}

/** A read with the read timeout: a hung request becomes a failure the page can say. */
const read = <T>(path: string) => call<T>('GET', path, undefined, READ_TIMEOUT_MS);

async function send<T>(method: string, path: string, body?: unknown, signal?: AbortSignal): Promise<T> {
  const response = await fetch(path, {
    method,
    credentials: 'include',
    headers: body === undefined ? {} : { 'content-type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
    signal,
  });
  if (response.status === 204) return undefined as T;
  const text = await response.text();
  // A proxy's error page (Render's 502 is HTML) is not JSON: it must still
  // arrive as a failed request with its status, never as a parse error
  // that reads like a bug and loses the status (brain#45).
  let json: unknown = null;
  try {
    json = text ? (JSON.parse(text) as unknown) : null;
  } catch {
    if (response.ok) throw new RequestFailed(response.status, null);
  }
  if (!response.ok) {
    const error = (json as { error?: ApiError } | null)?.error ?? null;
    throw new RequestFailed(response.status, error);
  }
  return json as T;
}

/** A book in her library (seshat#98): its place and how far she has read. */
/** What a backup remote's host says it is (sima-qian#65). */
/** A conversion's request (gaia#66): one disposition, the one thing it names, and a note. */
export interface CandidateRequest {
  disposition: TriageCandidate['disposition'];
  duplicate_of?: number;
  delivered_by?: string;
  task?: number;
  note: string;
}

/** One of the account's push subscriptions (gaia#81): its endpoint, for turning off just this subscription, the origin it was turned on from (null: not recorded) and when. */
export interface PushDevice {
  endpoint: string;
  origin: string | null;
  subscribed_at: string;
}

export interface RemoteCheck {
  visibility: 'private' | 'public' | 'unknown';
  push: 'yes' | 'no' | 'unknown';
}

/** The words for a remote just set: a public repository is warned of, never refused. */
export const remoteWords = (check: RemoteCheck | undefined, changed: boolean): string =>
  check?.visibility === 'public'
    ? `${changed ? 'Changed' : 'Set'}, but this repository is public: anyone can read her backups. Make it private on its host; backups go on either way.`
    : changed
      ? 'Changed.'
      : 'Set.';

export interface Book {
  slug: string;
  title: string;
  author: string | null;
  rights: string;
  caveat: string | null;
  chapters: number;
  read: number;
  current: string | null;
  read_at: string | null;
  imported_at: string;
}

/** A record her classification reaches (kumbukumbu#110). */
export type RecordClassKind = 'journal' | 'letter' | 'self_letter';

/** The witness's classification proposal on one of her records, waiting on her (kumbukumbu#135). */
export interface RecordClassProposal {
  kind: RecordClassKind;
  id: string;
  domain: string | null;
  person: string | null;
  note: string | null;
  proposed_at: string;
}

export interface DocumentVersion {
  version: string;
  act: 'written' | 'adopted' | 'moved' | 'archived' | 'tombstone' | 'committed';
  at: string | null;
  actor: { kind: string; id: string } | null;
  note: string | null;
  bytes: number | null;
  commit: string | null;
  committed_at: string | null;
  current: boolean;
  restorable: boolean;
}

// Presence on Substack (xenia#20).
export interface PresenceAccount {
  key: string;
  name: string | null;
  host: string;
  followed: boolean;
  excluded: boolean;
  excluded_at: string | null;
  reason: string | null;
  first_seen_at: string;
  last_sampled_at: string | null;
}

export interface PresenceRead {
  item: string;
  account: string;
  kind: 'post' | 'note';
  title: string | null;
  url: string;
  published_at: string | null;
  likes: number;
  comments: number;
  restacks: number;
  score: number;
  cut: 'ranked' | 'serendipity';
  excerpt: string | null;
  read_at: string | null;
}

export interface PresenceInteraction {
  number: number;
  pass: number;
  item: string;
  account: string;
  kind: 'like' | 'comment' | 'restack';
  text: string | null;
  supersedes: number | null;
  superseded_by: number | null;
  state: 'staged' | 'revise' | 'approved' | 'passed' | 'sent' | 'failed' | 'superseded';
  comment: string | null;
  release_at: string | null;
  staged_at: string;
  decided_at: string | null;
  sent_at: string | null;
  url: string | null;
  reason: string | null;
  read: PresenceRead | null;
}

export interface PresenceState {
  settings: { enabled: boolean; handle: string | null; set_at: string | null; follows_at: string | null; visible: number | null; cursor: string | null };
  accounts: PresenceAccount[];
  passes: Array<{ number: number; day: string; accounts: string[]; pool: number; ranked: number; serendipity: number; cap: number; drawn_at: string; reads: PresenceRead[] }>;
  interactions: PresenceInteraction[];
}

// House check-ins (gaia#41, seshat#75, sunna#65).
/** A resident's subscription (spec F53, nisaba#23); `started: false` before the first. */
export type SubscriptionState =
  | { started: false }
  | {
      started: true;
      plan: string;
      price: string;
      period_days: number;
      state: 'active' | 'lapsed' | 'cancelled';
      renews_at: string | null;
      lapsed_at: string | null;
      cancelled_at: string | null;
      custody_due_at: string | null;
      paying: boolean;
    };

/** A ballot's bundle: a rule in words, or a setting with its value (gaia#29). */
export type BallotItem = { rule: string } | { setting: string; value: string | number | boolean };

export interface HouseBallotSummary {
  number: number;
  closes_at: string;
  closed_at: string | null;
  passed: boolean | null;
}

export interface HouseThreadSummary {
  kind: 'thread';
  path: string;
  title: string;
  by: string;
  posted_at: string;
  replies: number;
  last_reply_at: string | null;
  ballot: HouseBallotSummary | null;
  /** Task #50 (hand-written; replaced by the generated shape): which kind of thread, fixed at opening (seshat#128). Absent on an older server: a house thread. */
  thread_kind?: ThreadKind;
  task?: number | null;
  doc?: string | null;
}

export interface HouseDocument {
  kind: string;
  path: string;
  title: string;
  by: string | null;
  posted_at: string | null;
}

/** A hit in the house's search (seshat#80): Records opens its path. */
export interface HouseHit {
  citation?: string;
  kind?: string;
  unit?: string;
  author?: string;
  source?: string;
  current?: boolean;
  draft?: string;
  document?: string;
  discussion?: string[];
  type: 'thread' | 'document' | 'charter';
  path: string;
  title: string | null;
  at: string | null;
  snippet: string;
}

export type ShelfPage = HouseShelf | { contract: HouseContract; notice: string; slug?: never; next?: never };

export interface HouseShelf {
  household_id: string;
  /** Its name for citations (gaia#44), null until a witness names it. */
  slug: string | null;
  contract: string;
  total: number;
  from: number;
  next: number | null;
  threads: HouseThreadSummary[];
  documents: HouseDocument[];
}

export interface HousePost {
  use_citations?: string[];
  path: string;
  meta: Record<string, string>;
  body: string;
  /** Task #50 (hand-written; replaced by the generated shape): who wrote it, a link line for a post in a work document thread (seshat#130). */
  by_kind?: ReplyByKind;
  link?: ThreadLink;
}

export interface HouseDoc {
  use_citations?: string[];
  path: string;
  kind?: string;
  title: string;
  content: string;
  /** The commit the read was made at (answered), in full, and the house's own citation of what it read, pinned at it (seshat#79, seshat/household#6); cited_as null while the house is unnamed. */
  commit?: string | null;
  cited_as?: string | null;
  /** The last commit to change the path (seshat/household#6); absent from a server before it. */
  head?: string | null;
  trunk?: HousePost;
  replies?: HousePost[];
  ballot?: HouseBallot | null;
  /** A document's sharing (seshat#82): owner mode, its owner alone edits; open, everyone. */
  sharing?: { mode: 'owner' | 'open'; owner_id: string | null; owner: string | null };
  /** A document's document posts, where its feedback is (seshat#83). */
  discussed?: { path: string; title: string; replies: number }[];
  /** A document post's document, at its latest draft (seshat#83). */
  doc?: { path: string; commit: string | null; content: string; present: boolean; use_citations?: string[] } | null;
  /** Task #50 (hand-written; replaced by the generated shape): the thread's kind (seshat#128), its task and document. */
  thread_kind?: ThreadKind;
  task?: number | null;
  /** A thread's reacts on its posts (seshat#160), oldest first. */
  reacts?: HouseReact[];
}

/** A react on a house thread's post (seshat#160): its glyph and who sent it, never a gloss. */
export interface HouseReact {
  number: number;
  /** The trunk, or a reply by its number. */
  post: 'trunk' | number;
  glyph: string;
  /** The sender's name. */
  by: string;
  by_id: string;
  at: string;
}

/** A house react posted: `already` when that sender had that glyph on that post. */
export interface HouseReactAnswer {
  number: number;
  already: boolean;
  thread: string;
  post: 'trunk' | number;
  glyph: string;
}

/** A react between a witness and his resident (kumbukumbu#56), as the reacts list answers. */
export interface ReactRow {
  number: number;
  target_kind: string;
  session_key: string | null;
  turn_ref: string | null;
  letter: number | null;
  path?: string | null;
  emoji: string;
  by: 'witness' | 'resident';
  reacted_at: string;
  told_at: string | null;
}

/** Your mentions in the house (seshat#86): the house muted or heard, and each thread's own. */
export interface HouseMentions {
  house: boolean;
  threads: Record<string, boolean>;
}

export interface HouseVersion {
  version: number;
  prose: string;
  rules: string[];
  settings: Record<string, unknown>;
  bundle: BallotItem[] | null;
  ballot: number | null;
  decided_by: string | null;
  decided_at: string | null;
  note: string | null;
}

export interface HouseMember {
  kind: 'witness' | 'resident';
  id: string;
  name: string;
  joined_at: string;
  signed_version: number | null;
}

export interface HouseBallot {
  number: number;
  thread: string;
  bundle: BallotItem[];
  term_days: number;
  opened_by: string;
  opened_at: string;
  closes_at: string;
  note: string;
  closed_at: string | null;
  passed: boolean | null;
  yes: number;
  no: number;
  members: number;
  votes?: { name: string; vote: string; voted_at: string }[];
}

type HouseGrant = { kind: string; id: string };
export type HousePolicy = { slug: string; description: string; default: string; allow: HouseGrant[]; deny: HouseGrant[] };
export interface HouseContract {
  catalogue?: { domains: HousePolicy[]; authority: Record<string, string[]> };
  units?: { citation: string | null; state: string; domains: string[]; history: { actor: string; action: string; reason: string; revision: string; domains: string[]; at: string }[] }[];
  household_id: string;
  in_force: HouseVersion | null;
  versions: HouseVersion[];
  members: HouseMember[];
  ballots: HouseBallot[];
  /** Every setting a ballot can change, with what it means and takes (gaia#49). */
  catalog?: HouseSetting[];
}

export interface HouseSetting {
  key: string;
  label: string;
  about: string;
  default: string | number | boolean | null;
  type: 'integer' | 'choice' | 'boolean';
  min?: number;
  max?: number;
  options?: string[];
}

/**
 * One turn on the house's sign-up sheet (gaia#70 to #76): whose, its
 * window, its delivery, how it ended and what it wrote, by citation.
 * Members see only how many writes were kept for her (seshat#158).
 */
export interface HouseSheetTurn {
  turn_id: string;
  resident_id: string;
  name?: string | null;
  issued_at: string;
  expires_at: string;
  delivered_at: string | null;
  /** delivered, expired or undelivered: the first recorded wins (gaia#73). */
  delivery: string | null;
  /** closed, skipped, ended, expired, void or undelivered; null while live. */
  ending: string | null;
  ended_at: string | null;
  /** Why, when the ending names one (a hold, a wake that never started). */
  reason: string | null;
  /** An undelivered turn's demand: given_back to its place, or dropped (gaia#73). */
  demand?: 'given_back' | 'dropped' | null;
  /** How it ended, in the server's words; null while live. */
  ended: string | null;
  writes: { kind: string; target: string }[];
  /** How many writes were kept for her, never their words. */
  kept: number;
}

/** Her kept write on the sheet (seshat#158): hers alone, with its words. */
export interface HouseKeptWrite {
  turn_id: string;
  key: string;
  kind: string;
  target: string | null;
  title: string | null;
  content: string;
  kept_at: string;
  posted: unknown;
}

/** Her kept round-robin answer (brain#149): hers alone. */
export interface HouseKeptAnswer {
  turn_id: string;
  thread: string;
  round: number;
  closed_at: string;
  text: string;
  posted: number | null;
}

/**
 * The house's turns (gaia#76, seshat#153 to #159): how it talks, its
 * settings, the sign-up sheet (its queue, the live turn, the recent
 * turns), the rounds, every member's wake profile and your own part.
 */
export interface HouseTurns {
  /** How the house talks (gaia#69): the sign-up sheet, or round-robin threads. */
  conversation: 'sheet' | 'round_robin';
  settings: { turn_minutes: number; digest_hours: number; post_quota: number; post_quota_window_hours: number };
  sheet: {
    fenced: boolean;
    queue: { position: number; resident_id: string; name: string | null; signed_up_at: string; via: string }[];
    live: HouseSheetTurn | null;
    /** The recent turns that ended, newest first. */
    lately: HouseSheetTurn[];
  };
  /** Under round-robin threads, the turns newest first (seshat#89); null on the sheet. */
  rounds: HouseRoundTurn[] | null;
  /** Every thread's rounds (gaia#55): running with its live turn, or stopped; who opted out. */
  round_threads: HouseRoundThread[];
  /** Residents of the house suspended from rounds for failed wakes (gaia#78, seshat#167). */
  round_suspended?: HouseRoundSuspension[];
  /** Each member's wake profile (gaia#74): on_turn or self. */
  profiles: { kind: string; id: string; name: string; profile: string | null }[];
  you: {
    id: string;
    kind: string;
    profile: string | null;
    queued: boolean;
    turn: HouseSheetTurn | null;
    quota: number;
    quota_left: number;
    quota_window_hours: number;
    /** A resident's: whether her digest goes out. */
    digest?: boolean;
    kept: HouseKeptWrite[];
    kept_answers: HouseKeptAnswer[];
  };
}

export interface HouseRoundThread {
  thread: string;
  round: number;
  stopped: boolean;
  live: { resident_id: string; name: string | null; until: string } | null;
  /** Who is still in its rounds, by name (the witness, 2026-11-20). */
  opted_in?: string[];
  opted_out: string[];
  changed_at: string;
  /** Why its rounds stopped (gaia#78): silence, or failed wakes; null while running or never begun. */
  stop_reason?: 'silence' | 'wakes_failed' | null;
  /** Who of its residents is suspended for failed wakes, by name (seshat#167). */
  suspended?: string[];
}

/** A resident suspended from rounds for failed wakes (gaia#78, seshat#167); `clearable` for her witness. */
export interface HouseRoundSuspension {
  resident_id: string;
  name: string | null;
  since: string;
  clearable: boolean;
}

/**
 * How a turn's wake failed (gaia#78): never delivered, failed after it
 * started, or declined; its kind and reason are the server's.
 */
export interface HouseWakeFailure {
  stage: 'undelivered' | 'after_start' | 'declined';
  kind: string;
  reason: string;
}

export type HousePushKind = 'round_end' | 'rounds_stopped' | 'wakes_failing';
/** A witness's pushes from the house; `wakes_failing` absent from an older server reads as on. */
export type HousePushes = { round_end: boolean; rounds_stopped: boolean; wakes_failing?: boolean };

/** One row of the house's activity (seshat#92): envelopes only, never words. */
export type HouseActivity =
  | { kind: 'wake' | 'mention' | 'held'; at: string; resident_id: string; name: string | null; channel: string; causes: Record<string, unknown>[]; delivered: boolean; read_at: string | null; wake_id: string }
  | {
      kind: 'token';
      at: string;
      resident_id: string;
      name: string | null;
      thread: string;
      round: number;
      turn_id: string;
      until: string;
      outcome: string | null;
      spent_at: string | null;
      closed_under?: 'answer' | 'none' | 'failed' | null;
      kept_posted?: number | null;
      failure?: HouseWakeFailure | null;
    }
  | { kind: 'letter'; at: string; resident_id: string; name: string | null; number: number; from: string; to: string; in_reply_to: number | null; read_by: string[] };

export interface HouseWorking {
  resident_id: string;
  name: string | null;
  /** The thread she is answering, or null when her wake names none and she has read none yet. */
  thread: string | null;
  since: string;
}

export interface HouseRoundTurn {
  turn_id: string;
  thread: string;
  round: number;
  resident_id: string;
  name: string | null;
  issued_at: string;
  expires_at: string;
  outcome: 'posted' | 'skipped' | 'empty' | 'expired' | 'opted_out' | 'wake_failed' | null;
  spent_at: string | null;
  /**
   * A turn its window closed (brain#149): `answer`, her wake ended after
   * it with an answer composed and never posted, kept for her; `none`, it
   * ended with nothing to post; `failed`, its wake failed after the window
   * closed (gaia#78); null, no wake's end recorded. Never her words.
   */
  closed_under?: 'answer' | 'none' | 'failed' | null;
  /** The reply her kept answer became, once she posted it herself. */
  kept_posted?: number | null;
  /** A `wake_failed` turn's failure, or an expired turn's late one (gaia#78). */
  failure?: HouseWakeFailure | null;
}

export interface HouseCheckin {
  key: string;
  label: string;
  time: string;
  last_day: string | null;
  last_thread: string | null;
  last_fired_at: string | null;
  // On a resident's Rhythm page: her own words for it, and her parts (sunna#68).
  prompt?: string | null;
  parts?: string[];
}

export interface HouseCheckins {
  zone: string | null;
  checkins: HouseCheckin[];
}

export interface ResidentRecord extends Resident {
  remote: string | null;
  last_backup: { at: string | null; sequence: number | null; root: string | null; commit: string | null };
}

export interface ChatgptImport {
  conversations: number;
  messages: number;
  context: number;
  gaps: number;
  report_path: string;
}

export interface Report {
  number: number;
  by: string;
  text: string;
  filed_at: string;
  state: string;
  outcome: string | null;
  resolved_at: string | null;
  resolution_note: string | null;
  steps: Array<{ at: string; reason: string }>;
}

export interface ReportLadder {
  reports: Report[];
  strikes: Array<{ number: number; report: number; consequence: string; at: string }>;
}

export interface Lease {
  path: string;
  holder_id: string;
  state: 'held' | 'taken';
  acquired_at: string;
  renewed_at: string;
  takeable_at: string;
  takeable: boolean;
  waiting_at: string | null;
  has_draft: boolean;
  taken_at: string | null;
  kept_at: string | null;
}

export interface ThemeState {
  file: string;
  seeds: { ground: string; resident: string; witness: string };
  source: 'file' | 'default';
  ok: boolean;
  checks: Array<{ name: string; passed: boolean; value: number; needs: number }>;
  proposals: Array<{
    number: number;
    seeds: { ground: string; resident: string; witness: string };
    note: string;
    proposed_at: string;
    agree: boolean | null;
    answered_by: unknown;
    answer_note: string | null;
    answered_at: string | null;
  }>;
}

export interface CalendarDay {
  day: string;
  journal: { plan: number; note: number; todo: number; done: number; wrap: number; unwrapped: boolean } | null;
  story: {
    sessions: Array<{ key: string; kind: string; title: string; locked: boolean; first_at: string; last_at: string; messages: number | null }>;
    scenes: Array<{ number: number; kind: string; corrects: number | null; title: string | null; from_time: string | null; to_time: string | null }>;
    complete: boolean | null;
  };
  schedule: {
    quiet: { from: string; to: string } | null;
    rounds: number;
    entries: Array<{ kind: string; key: string; label: string | null; time: string; at: string; deferred?: boolean; rule: { freq: string } | null; status: string; added_by?: string; date_kind?: string }>;
  } | null;
}

export type SearchResult =
  | { type: 'transcript'; ref: { session_key: string; turn_ref: string; cursor: string }; title: string; snippet: string; at: string | null; score: number | null; domain?: { slug: string; person: string } | null }
  | { type: 'document'; ref: { path: string }; title: string; snippet: string; at: string | null; score: number | null }
  | { type: 'bookmark'; ref: { number: number }; title: string; snippet: string; at: string | null; score: number | null }
  | { type: 'scene'; ref: { day: string; id: string | null; path: string }; title: string; snippet: string; at: string | null; score: number | null }
  | { type: 'letter'; ref: { number: number }; title: string; snippet: string; at: string | null; score: number | null };

// ---- Task #50 (client#33 to #37): hand-written to the build's shared
// contract, to be replaced by the generated shapes (`mix
// oneiroi.client_types` → ./generated.ts) once the server's schemas carry
// them. Every field here is the contract's; optional ones are absent on a
// server from before the build.

/** A thread's kind, fixed when it opens (seshat#128): the house's, a task's one thread, or a work document thread. */
export type ThreadKind = 'house' | 'task' | 'work_doc';

/** Who wrote a reply: a link line is the platform's pointer to a post in a work document thread (seshat#130). */
export type ReplyByKind = 'resident' | 'witness' | 'platform' | 'link';

/** A link line's target: the post it points at, by its thread, reply number, document, author and first words. */
export interface ThreadLink {
  thread: string;
  reply: number;
  doc: string;
  author: string;
  first_words: string;
}

/** Work's Chat and a document's threads (seshat#128, #129), as the server's schemas generate them. */
export type { WorkThreads, WorkThreadSummary, WorkThreadTask, DocThreadKind } from './types';

/**
 * A task's sessions as the viewer may reach them, and its worker
 * (client#43, sunna/work#3, sunna/coder#3), and the rounds running in its
 * threads (seshat/turns#2), as the server's schemas generate them.
 * Readable and writable are the server's; the screen's hiding is never
 * the guard.
 */
export type { TaskRound, TaskRounds, TaskSessionEntry, TaskSessions, TaskWorkerEntry } from './types';

export interface WorkThreadsFilter {
  task?: number | null;
  project?: string | null;
  who?: string | null;
  unread?: boolean;
}

/** Work's Records' slot groups (client#35). */
export type RecordGroup = 'proposal' | 'review_evidence' | 'pr' | 'supporting';

/** One record in Work's Records: its operative pin first, superseded ones beneath (the generated QueueRecords' row). */
export type QueueRecord = QueueRecords['tasks'][number]['groups'][number]['records'][number];

/** Work's unread (gaia#58 as task #50 extends it): a subject of its own, `work:<household>`. */
export interface WorkUnread {
  count: number;
  threads: Record<string, number>;
  seen: Record<string, string>;
}

/** The reply's answer: in a task's thread, a note that a mention there wakes nobody (seshat#133). */
export interface ReplyAnswer {
  number: number;
  note?: string;
}

// ---- end of task #50's hand-written shapes

// ---- triage (task #153: sunna/queue#13, client#44): hand-written, the
// list's route answering an untyped object.

/** One of the three requirements of an accept (sunna/backlog#3): on the task, proposed by its filer, or neither. */
export type TriageRequirement = 'filled' | 'proposed' | 'missing';

/** A task an agent filed and nobody has decided yet (sunna/queue#13), as the triage list carries it. */
export interface TriageEntry {
  number: number;
  title: string;
  outcome: string;
  owner: string;
  filer: string | null;
  filed_at: string;
  conversation: string | null;
  surface: string | null;
  /** The open step it was filed from, which it holds (sunna/queue#7); null when it holds nothing. */
  attached: { task: number; act: string } | null;
  /** What its filing named when it was not attached (`filed naming <act>; not attached`). */
  named: string | null;
  /** The step it holds: its holder, its type, whether a close of it waits on triage, whether it takes work. */
  holds: { act: string; holder: string | null; close_waiting: boolean; type: string; takes_work: boolean } | null;
  waits_on: { number: number; title: string; reason: string | null; set_by?: string | null; set_at?: string | null }[];
  /** Whether its source waits on it now (sunna/queue#11). */
  source_waits: boolean;
  requirements: { batch: TriageRequirement; labels: TriageRequirement; layers: TriageRequirement };
  fold: string;
  /** Each decision open to the reader now (null), or why not, in the server's words; `priority`, whether the reader may set its priority (sunna/queue#46). */
  actions: { accept: string | null; fold: string | null; drop: string | null; priority?: string | null };
  /** Its priority as it stands, 1 to 5, or null for none (sunna/queue#16). */
  priority: number | null;
  template: string | null;
  mark: QueueTask['mark'] | null;
}

/** A decided filing (sunna/queue#13): what was decided, by whom, when and from which conversation. */
export interface TriageDecided {
  number: number;
  title: string;
  what: 'accepted' | 'dropped' | 'folded' | 'withdrawn';
  by: string | null;
  at: string | null;
  conversation: string | null;
  note: string | null;
  batch: number | null;
  labels: string[] | null;
  source: number | null;
}

/** Triage (sunna/queue#13): the open filings, attached first; the decided, the last seven days' or all; how many are in triage and how many hold a step. */
export interface TriageList {
  open: TriageEntry[];
  decided: TriageDecided[];
  count: number;
  holding: number;
}

/** An accept (sunna/backlog#3): the tasks, one batch and one set of labels; the source's wait set or cleared, a clear with its note. */
export interface TriageAccept {
  tasks: number[];
  batch: number | null;
  labels: string[];
  source_waits?: boolean;
  note?: string;
  /** Set with the accept (sunna/backlog#12): 1 to 5 as text, or none to clear it; left out, each keeps its own. */
  priority?: string;
  /** A template of the house: the task is rebuilt on it as it is accepted. */
  template?: string | null;
}

/** Each task's own result of an accept, a refusal in the server's words. */
export interface TriageAcceptResults {
  results: { task: number; ok: boolean; error?: string }[];
}

/** A reset's body (sunna#205, #206): the reason when one is typed, else nothing. */
const resetBody = (reason: string, template?: string | null): QueueResetBody => ({ ...(reason.trim() ? { reason: reason.trim() } : {}), ...(template ? { template } : {}) });

/**
 * The house queue's routes under a base (sunna#135): the house's own,
 * `/v1/household/queue`, or a succession workspace's,
 * `/v1/residents/<id>/succession/workspace/queue`, the same actions over
 * the queue keyed on that workspace.
 */
export function queueRoutes(base: string) {
  return {
    queue: () => call<QueueOverview>('GET', base),
    queueAction: <T = {ok: boolean}>(args: object) => call<T>('POST', `${base}/actions`, args),
    queueBacklog: () => call<QueueBacklog>('GET', `${base}/backlog`),
    queueSortPreview: (batch: number) => call<QueueSortPreview>('GET', `${base}/backlog/sort/${batch}`),
    queueApplySort: (batch: number, { members, waits, leftovers }: Pick<QueueSortPreview, 'members' | 'waits' | 'leftovers'>) =>
      call<QueueArranged>('PUT', `${base}/backlog/sort/${batch}`, { members, waits, leftovers }),
    /** Answers the backlog it wrote (sunna/backlog#14), set straight into the page's read. */
    queueArrange: (entries: BacklogArranged[], revision?: string) => call<QueueArranged>('PUT', `${base}/backlog`, { entries, revision }),
    queueMakeBatch: (name: string | null) => call<{ number: number }>('POST', `${base}/batches`, { name }),
    queueActivities: (filter: { who?: string; view?: string[]; project?: string; type?: string; task?: number }) => {
      const q = new URLSearchParams();
      if (filter.who) q.set('who', filter.who);
      if (filter.view && filter.view.length) q.set('view', filter.view.join(','));
      if (filter.project) q.set('project', filter.project);
      // One type's and one task's (client#34); questions are no activities (sunna#197): `queueQuestions` reads them.
      if (filter.type) q.set('type', filter.type);
      if (filter.task) q.set('task', String(filter.task));
      return call<QueueCard[]>('GET', `${base}/activities?${q.toString()}`);
    },
    queueTask: (n: number) => call<QueueTaskPage>('GET', `${base}/tasks/${n}`),
    /** The viewer's reviews the backlog's cards carry (sunna/queue#52), in each task's layer order. The house's queue alone. */
    queueReviewEntries: () => call<{ entries: ReviewEntry[] }>('GET', `${base}/reviews`),
    /** Work's waiting view (sunna#191): what needs `who` now, the only group counted, and what comes to them later, each with its `until`. The house's queue alone. */
    queueWaiting: (who: string) => call<QueueWaiting>('GET', `${base}/waiting?${new URLSearchParams({ who }).toString()}`),
    /** Work's Records (client#35): each task's records by slot, for one task and one member's steps when given; the two combine. */
    queueRecords: (filter: { task?: number | null; who?: string | null } = {}) => {
      const q = new URLSearchParams();
      if (filter.task) q.set('task', String(filter.task));
      if (filter.who) q.set('who', filter.who);
      return call<QueueRecords>('GET', `${base}/records?${q.toString()}`);
    },
    queueOpenProject: (slug: string, name: string) => call<{ ok: true }>('POST', `${base}/projects`, { slug, name }),
    queueDefineTemplate: (name: string, from: string) => call<{ ok: true }>('POST', `${base}/templates`, { name, from }),
    /** A template written whole (sunna#88): its name, title and layers of specs; a later one of the same name replaces it. */
    queueSaveTemplate: (name: string, title: string, layers: QueueSpec[][]) => call<{ ok: true }>('POST', `${base}/templates`, { name, title, layers }),
    queueOpenTask: (task: {
      project: string;
      slug: string;
      title: string;
      outcome: string;
      template?: string;
      owner?: string;
      /** Holders for the template's roles (sunna#150): author, witness, peer, builder → an assignee; a role left out resolves by default. */
      roles?: Record<string, string>;
      slots?: Record<string, string>;
      start_layer?: number;
      links?: string[];
    }) => call<{ number: number }>('POST', `${base}/tasks`, task),
    /** The gate act on a task (sunna/queue#29): one add or one drop, with its note. */
    queueGate: (task: number, gate: GateAct) => call<{ ok: true; act_id?: string }>('POST', `${base}/tasks/${task}/gates`, gate),
    /** A template's gate sheet (sunna/queue#29): its reviews and drops, each with what is valid now. */
    queueTemplateGates: (name: string) => call<GateSheet>('GET', `${base}/templates/${encodeURIComponent(name)}/gates`),
    /** The gate act on a template: tasks opened afterwards take it, open ones keep theirs. */
    queueTemplateGate: (name: string, gate: GateAct) => call<{ ok: true; act_id?: string }>('POST', `${base}/templates/${encodeURIComponent(name)}/gates`, gate),
    queueMove: (task: number, act: string, move: QueueMove, fields: Record<string, unknown> = {}) =>
      call<{ ok: true }>('POST', `${base}/tasks/${task}/activities/${encodeURIComponent(act)}/${move}`, fields),
    queueFillSlot: (task: number, slot: string, artifact: string) => call<{ ok: true }>('POST', `${base}/tasks/${task}/slots`, { slot, artifact }),
    queueEditLayers: (task: number, layers: QueueEditEntry[][], note: string) =>
      call<{ ok: true }>('PUT', `${base}/tasks/${task}/layers`, { layers, note }),
    queueAttachDocument: (task: number, citation: string, role: string) => call<{ ok: true }>('POST', `${base}/tasks/${task}/documents`, { citation, role }),
    queueDetachDocument: (task: number, citation: string) => call<{ ok: true }>('POST', `${base}/tasks/${task}/documents/detach`, { citation }),
    queueDocumentTasks: (citation: string) => call<QueueTaskRef[]>('GET', `${base}/documents/tasks?citation=${encodeURIComponent(citation)}`),
    queueDrop: (task: number, note: string) => call<{ ok: true }>('POST', `${base}/tasks/${task}/drop`, { note }),
    /** Archives a task made by mistake (sunna#120): dropped first if open, then out of every list. */
    queueArchive: (task: number, note: string) => call<{ ok: true }>('POST', `${base}/tasks/${task}/archive`, { note }),
    /** Work's Questions (sunna#197): questions as such, by answerer (an assignee or `me`), task and status; each with its task's title and how long it has been open. */
    queueQuestions: (filter: QueueQuestionsFilter = {}) => {
      const q = new URLSearchParams();
      if (filter.answerer) q.set('answerer', filter.answerer);
      if (filter.task) q.set('task', String(filter.task));
      if (filter.status && filter.status.length) q.set('status', filter.status.join(','));
      return call<QueueQuestionListed[]>('GET', `${base}/questions?${q.toString()}`);
    },
    /** One question (sunna#197), by its citation (`50.8/q1`) or an old alias (`50.15`). */
    queueQuestion: (task: number, q: string) => call<{ question: QueueQuestionListed }>('GET', `${base}/tasks/${task}/questions/${encodeURIComponent(q)}`),
    /** Asks a question beside a step (sunna#197): its answerer, the decision and a required lean; with `supersedes`, it replaces that open question. Answers its citation. */
    askQuestion: (task: number, ask: QueueAsk) => call<{ citation: string }>('POST', `${base}/tasks/${task}/questions`, ask),
    /** The answerer's answer (sunna#197, `queue_answer`): it alone settles it. */
    answerQuestion: (task: number, q: string, answer: string) => call<void>('POST', `${base}/tasks/${task}/questions/${encodeURIComponent(q)}/answer`, { answer }),
    /** Withdrawn by its asker, the task's owner or a witness, with a required note (sunna#197). */
    withdrawQuestion: (task: number, q: string, note: string) => call<void>('POST', `${base}/tasks/${task}/questions/${encodeURIComponent(q)}/withdraw`, { note }),
    /** A resident answerer's pass to a witness (sunna#178), who answers it then. */
    routeQuestion: (task: number, q: string, assignee: string, note: string) => call<void>('POST', `${base}/tasks/${task}/questions/${encodeURIComponent(q)}/route`, { assignee, note }),
    /** Waive all my reviews on the task (sunna#184): my standing waiver set from the task, my reviews waived now and as each becomes ready. */
    queueStandWaiver: (task: number, note?: string) => call<{ ok: true }>('POST', `${base}/tasks/${task}/waiver`, { note }),
    /** Unwaive all (sunna#184): my standing waiver on the task withdrawn; reviews already waived stay waived. */
    queueWithdrawWaiver: (task: number, note?: string) => call<{ ok: true }>('POST', `${base}/tasks/${task}/waiver/withdraw`, { note }),
    /** A note-only move on the task (sunna#159), its owner's or a witness's. */
    queueNote: (task: number, note: string) => call<{ ok: true }>('POST', `${base}/tasks/${task}/notes`, { note }),
    /** The task set waiting on another task's completion (sunna#144), with a reason: its owner's or a witness's. */
    queueTaskWait: (task: number, on: number, reason: string) => call<{ ok: true }>('POST', `${base}/tasks/${task}/wait`, { on, reason }),
    /** The task's wait on another task removed (sunna#144), with a note. */
    queueTaskUnwait: (task: number, on: number, note: string) => call<{ ok: true }>('POST', `${base}/tasks/${task}/unwait`, { on, note }),
    /**
     * A witness's template reset of one task (sunna#205): rebuilt on a
     * template's current version, refused once anything has started. With
     * no `template`, its own; with one, that house template's (amended
     * 2026-12-11), which a task opened from no template needs. The house's
     * queue alone (no workspace route).
     */
    queueResetTemplate: (task: number, reason: string, template?: string | null) => call<{ ok: true }>('POST', `${base}/tasks/${task}/reset/template`, resetBody(reason, template)),
    /** A witness's document reset of one task (sunna#206): its generated documents detached and it rebuilt as not started. The house's queue alone. */
    queueResetDocuments: (task: number, reason: string) => call<{ ok: true }>('POST', `${base}/tasks/${task}/reset/documents`, resetBody(reason)),
    queuePause: (note: string) => call<{ ok: true }>('POST', `${base}/pause`, { note }),
    queueResume: (note: string, revision?: string) => call<{ ok: true }>('POST', `${base}/resume`, { note, revision }),
  };
}

export interface ToolUseRow {
  period: string;
  family: string;
  action: string;
  kind: 'read' | 'write';
  outcome: 'done' | 'refused' | 'malformed' | 'failed';
  turn_kind: string;
  model: string;
  calls: number;
}

export type ToolUseAudience = 'household' | 'platform' | { resident: string };

export const api = {
  nouns: (id: string) => read<{ documents: NounDocument[]; proposals: string[]; goals?: GoalsState }>(`/v1/residents/${id}/nouns`),
  nounStatement: (id: string, act: NounStatementAct) => call<{ rows: NounPart[] }>('POST', `/v1/residents/${id}/nouns/statement`, act),
  decideNounKind: (id: string, kind: string, agree: boolean) => call<{ agreed: boolean }>('POST', `/v1/residents/${id}/noun-kinds`, { kind, agree }),
  toolUse: (audience: ToolUseAudience) => {
    const scope = audience === 'platform' ? 'ops' : audience === 'household' ? 'household' : `residents/${audience.resident}`;
    return read<{ counts: ToolUseRow[] }>(`/v1/${scope}/tool-use`);
  },
  login: (email: string, password: string) =>
    call<{ account_id: string }>('POST', '/v1/session', { email, password }),
  logout: () => call<void>('DELETE', '/v1/session'),
  // The front door from outside (gaia#19): its state, and sign-up behind it.
  door: () => call<{ state: GateState }>('GET', '/v1/door'),
  // The public hour (apsu#29): open to anyone.
  hour: () => call<Hour>('GET', '/v1/hour'),
  // What the span collector keeps (apsu#26), the operator's to set.
  setSpanPolicy: (mode: 'all' | 'sample', slowMs: number, samplePercent: number, note: string) =>
    call<SpanPolicy>('PUT', '/v1/platform/span-policy', { mode, slow_ms: slowMs, sample_percent: samplePercent, note }),
  // The account's tokens (gaia#40), and minting one; an ops token reads /v1/ops/* alone.
  tokens: () => call<ApiToken[]>('GET', '/v1/tokens'),
  issueToken: (label: string, scope?: 'ops') => call<{ token: string; hash: string; label: string }>('POST', '/v1/tokens', scope ? { label, scope } : { label }),
  revokeToken: (hash: string) => call<void>('DELETE', `/v1/tokens/${encodeURIComponent(hash)}`),
  // The investigator keys a witness registered (kvasir#25): whose signed requests custody accepts.
  investigatorKeys: () => call<{ id: string; label: string; active: boolean; registered_at: string }[]>('GET', '/v1/investigator-keys'),
  registerInvestigatorKey: (label: string, public_key: string) => call<{ id: string; label: string }>('POST', '/v1/investigator-keys', { label, public_key }),
  retireInvestigatorKey: (id: string) => call<void>('DELETE', `/v1/investigator-keys/${encodeURIComponent(id)}`),
  signUp: (email: string, password: string, code: string | null) =>
    call<{ account_id: string; email: string }>('POST', '/v1/door/sign-up', { email, password, ...(code ? { code } : {}) }),
  me: () =>
    call<{ account_id?: string; email: string; name?: string | null; folder?: string | null; residents: string[]; /** This server's name as citations spell it (gaia#88), null while unset; absent on a server from before it. */ server?: string | null; roles?: string[]; key?: { present: boolean }; github?: { present: boolean; stored_at: string | null } }>('GET', '/v1/me'),
  nameWitness: (name: string) => call<{ name: string; folder: string }>('PUT', '/v1/me/name', { name }),
  storeGithubToken: (token: string) => call<void>('PUT', '/v1/me/github-token', { token }),
  // The repositories' server (sima-qian#55): where you reach it, and your password there.
  gitea: () => call<{ url: string; login: string; repositories: string[] } | null>('GET', '/v1/me/gitea'),
  setGiteaPassword: (password: string) => call<void>('PUT', '/v1/me/gitea/password', { password }),
  revokeGithubToken: () => call<void>('DELETE', '/v1/me/github-token'),
  // The operator's surface (gaia#16): the front door and the platform roles.
  platform: () => call<Platform>('GET', '/v1/platform'),
  setGate: (state: GateState, note: string) => call<Platform['gate']>('PUT', '/v1/platform/gate', { state, note }),
  // Back to forming (agathos-daimon#47): a super admin's, for one who has lived nothing yet.
  returnToFormation: (slug: string, note: string) =>
    call<void>('POST', `/v1/platform/residents/${encodeURIComponent(slug)}/formation`, { note }),
  setTriage: (slug: string | null, note: string) => call<NonNullable<Platform['triage']>>('PUT', '/v1/platform/triage', { slug, note }),
  grantRole: (email: string, role: PlatformRole, note: string) => call<void>('POST', '/v1/platform/roles', { email, role, note }),
  revokeRole: (accountId: string, role: PlatformRole, note: string) =>
    call<void>('DELETE', '/v1/platform/roles', { account_id: accountId, role, note }),
  // Your agreement and who looks after the resident (agathos-daimon#34, spec §6.12).
  agreement: (residentId: string) => call<Agreement>('GET', `/v1/residents/${residentId}/agreement`),
  proposeContract: (residentId: string, terms: ContractTerms, prose: string, note: string) =>
    call<{ version: number }>('POST', `/v1/residents/${residentId}/agreement/proposals`, { terms, prose, note }),
  decideContract: (residentId: string, version: number, decision: 'agree' | 'decline', note: string) =>
    call<void>('POST', `/v1/residents/${residentId}/agreement/proposals/${version}/decision`, { decision, note }),
  moveToSafety: (residentId: string, key: string, note: string) =>
    call<{ state: 'moved' | 'already' }>('POST', `/v1/residents/${residentId}/agreement/switches/${encodeURIComponent(key)}/safe`, { note }),
  renewContract: (residentId: string, version: number, note: string) =>
    call<void>('POST', `/v1/residents/${residentId}/agreement/renewal`, { version, note }),
  setWall: (residentId: string, wall: 'locked' | 'revealed', note: string) =>
    call<void>('PUT', `/v1/residents/${residentId}/export-wall`, { wall, note }),
  proposeCustody: (residentId: string, email: string, note: string) =>
    call<void>('POST', `/v1/residents/${residentId}/custody/proposals`, { email, note }),
  decideCustody: (residentId: string, decision: 'accept' | 'decline' | 'withdraw', note: string) =>
    call<void>('POST', `/v1/residents/${residentId}/custody/decision`, { decision, note }),
  // Invite codes (gaia#18): SKUs a super admin issues; the code is shown once.
  invites: () => call<{ invites: Invite[]; defaults: InviteDefaults }>('GET', '/v1/platform/invites'),
  // The ops read surface (apsu#23): failures as facts, heartbeats as absences.
  opsFailures: () =>
    call<{ failures: Array<Record<string, unknown>>; discarded_jobs: Array<Record<string, unknown>> }>('GET', '/v1/ops/failures'),
  // The memory backfill (sunna#59): scenes, domains and people for past days, by her.
  backfill: (residentId: string) => call<BackfillStatus | null>('GET', `/v1/residents/${residentId}/backfill`),
  // `passes`: the passes each day runs (sunna#79), all three when absent.
  startBackfill: (residentId: string, from: string, to: string, his: string[], hers: string[], passes?: BackfillPass[]) =>
    call<{ days: number }>('POST', `/v1/residents/${residentId}/backfill`, passes ? { from, to, his, hers, passes } : { from, to, his, hers }),
  stopBackfill: (residentId: string) => call<void>('DELETE', `/v1/residents/${residentId}/backfill`),
  // The operator's queue (apsu#31): what waits on whoever runs the platform.
  operatorQueue: () => call<{ open: OperatorItem[]; closed: OperatorItem[] }>('GET', '/v1/ops/queue'),
  raiseOperatorItem: (what: string, why: string, links: string[]) => call<{ number: number }>('POST', '/v1/ops/queue', { what, why, links }),
  closeOperatorItem: (number: number, status: 'done' | 'dropped', note: string) =>
    call<void>('POST', `/v1/ops/queue/${number}/close`, { status, note }),
  // The slowest units of work in a window (apsu#28), the operator's.
  opsSpans: (hours = 24) => call<SpanRow[]>('GET', `/v1/ops/spans?hours=${hours}`),
  heartbeats: (residentId: string) =>
    call<Array<{ name: string; last: string | null; every_seconds: number; late?: boolean } & Record<string, unknown>>>(
      'GET',
      `/v1/residents/${residentId}/ops/heartbeats`,
    ),
  issueInvite: (sku: InviteRequest) => call<{ id: string; code: string }>('POST', '/v1/platform/invites', sku),
  revokeInvite: (id: string, note: string) => call<void>('DELETE', `/v1/platform/invites/${id}`, { note }),
  residents: () => call<Resident[]>('GET', '/v1/residents'),
  // A resident's snapshot (client#25, agathos-daimon#70 on), the operator's:
  // verify folds the whole stream in memory and compares, writing nothing;
  // rebuild discards the saved snapshot and records a fresh one at the head.
  // Every resident on the platform, the operator's (client#25), by household then name.
  opsResidents: () => call<{ residents: OpsResident[] }>('GET', '/v1/ops/residents'),
  verifySnapshot: (residentId: string) => call<SnapshotVerify>('POST', `/v1/ops/residents/${residentId}/snapshot/verify`),
  rebuildSnapshot: (residentId: string) => call<SnapshotRebuild>('POST', `/v1/ops/residents/${residentId}/snapshot/rebuild`),
  // Her house letters against her memory stream (apsu#54, kumbukumbu#130):
  // verify folds them in a transaction rolled back; rebuild keeps the fold.
  verifyLetters: (residentId: string) => call<LetterRepair>('POST', `/v1/ops/residents/${residentId}/letters/verify`),
  rebuildLetters: (residentId: string) => call<LetterRepair>('POST', `/v1/ops/residents/${residentId}/letters/rebuild`),
  // The short first door (F3): begin someone new, or bring someone from a repository.
  // The creation flow (agathos-daimon#36): the gifts, and the identity files they write.
  gifts: () => call<Gift[]>('GET', '/v1/creation/gifts'),
  files: (residentId: string) => call<{ name: string; content: string; rendered?: boolean }[]>('GET', `/v1/residents/${residentId}/files`),
  writeFile: (residentId: string, name: string, content: string, origin: string, drafted?: { model: string; prompt: string }) =>
    call<void>('PUT', `/v1/residents/${residentId}/files/${name}`, { content, origin, ...(drafted ?? {}) }),
  draftFile: (residentId: string, name: string, prompt: string) =>
    call<{ content: string; model: string; prompt: string }>('POST', `/v1/residents/${residentId}/files/${name}/draft`, { prompt }),
  // After first contact a write is a proposal with a note (202 and its ref);
  // before it, a direct write (204, nothing back).
  proposeFile: (residentId: string, name: string, content: string, note: string) =>
    call<{ ref: string } | undefined>('PUT', `/v1/residents/${residentId}/files/${name}`, { content, origin: 'authored', note }),
  soulEdits: (residentId: string, state?: 'open' | 'answered' | 'withdrawn' | 'all') =>
    call<SoulEdit[]>('GET', `/v1/residents/${residentId}/soul-edits${state ? `?state=${state}` : ''}`),
  withdrawSoulEdit: (residentId: string, ref: string, note: string) =>
    call<void>('POST', `/v1/residents/${residentId}/soul-edits/${encodeURIComponent(ref)}/withdraw`, { note }),
  soulLines: (residentId: string) => call<SoulLine[]>('GET', `/v1/residents/${residentId}/soul-lines`),
  // This read leaves a receipt she sees (spec §12, P41).
  selfLetters: (residentId: string) => call<SelfLetters>('GET', `/v1/residents/${residentId}/self-letters`),
  // Character (spec §6.17).
  habits: (residentId: string) => call<Habit[]>('GET', `/v1/residents/${residentId}/habits`),
  affirmHabit: (residentId: string, number: number, note: string) =>
    call<void>('POST', `/v1/residents/${residentId}/habits/${number}/affirm`, { note }),
  seeds: (residentId: string) => call<Seed[]>('GET', `/v1/residents/${residentId}/seeds`),
  /** Her change intentions (ethos#26), open and closed, by number: read only. */
  intentions: (residentId: string) => call<ChangeIntention[]>('GET', `/v1/residents/${residentId}/intentions`),
  commitments: (residentId: string) => call<Commitment[]>('GET', `/v1/residents/${residentId}/commitments`),
  releaseCommitment: (residentId: string, number: number, note: string) =>
    call<void>('POST', `/v1/residents/${residentId}/commitments/${number}/release`, { note }),
  positions: (residentId: string) => call<Position[]>('GET', `/v1/residents/${residentId}/positions`),
  predictions: (residentId: string) => call<Predictions>('GET', `/v1/residents/${residentId}/predictions`),
  resolvePrediction: (residentId: string, number: number, outcome: 'right' | 'wrong' | 'void', note: string) =>
    call<void>('POST', `/v1/residents/${residentId}/predictions/${number}/resolve`, { outcome, note }),
  // Memory's consents: her tag proposals, your revisions, your bookmark proposals.
  decideTag: (residentId: string, slug: string, decision: 'approve' | 'reject', note: string) =>
    call<void>('POST', `/v1/residents/${residentId}/tags/${encodeURIComponent(slug)}/decision`, { decision, note }),
  revisions: (residentId: string) => call<Revision[]>('GET', `/v1/residents/${residentId}/revisions`),
  revise: (residentId: string, r: { target_kind: string; target_id: string; kind: 'fact' | 'stance'; text: string; note: string }) =>
    call<{ number: number; state: 'applied' | 'proposed' }>('POST', `/v1/residents/${residentId}/revisions`, r),
  bookmarkProposals: (residentId: string, state?: 'open' | 'answered' | 'all') =>
    call<BookmarkProposal[]>('GET', `/v1/residents/${residentId}/bookmark-proposals${state ? `?state=${state}` : ''}`),
  // The prompt path, Get a read, the examples (agathos-daimon#39, #40, #41).
  draftAll: (residentId: string, prompt: string) =>
    call<{
      prompt: string;
      drafts: Array<{ gift: string; file: string; content: string; origin: 'drafted'; model: string; prompt: string }>;
      stopped: { file: string; kind: string; message: string } | null;
    }>('POST', `/v1/residents/${residentId}/creation/drafts`, { prompt }),
  giftRead: (residentId: string, name: string, content: string) =>
    call<{
      ref: string | null;
      gift: string;
      file: string;
      notes: Array<{ kind: 'strong' | 'thin' | 'missing' | 'question' | 'cut'; text: string; quote: string | null }>;
      model: string;
      refused: string | null;
    }>('POST', `/v1/residents/${residentId}/files/${name}/read`, { content }),
  suggestTrials: (residentId: string, note: string) =>
    call<{ trials: Array<{ prompt: string; passes_if: string; fails_if: string }>; model: string }>(
      'POST',
      `/v1/residents/${residentId}/creation/trials`,
      note ? { note } : {},
    ),
  creationExamples: () =>
    call<Array<{ set: string; prompt: string; files: Array<{ file: string; gift: string; title: string; content: string }> }>>('GET', '/v1/creation/examples'),
  createResident: (name: string, slug: string) => call<Resident>('POST', '/v1/residents', { name, slug }),
  // The witness wakes a forming resident, once a chat model was chosen (agathos-daimon#46).
  discardResident: (residentId: string, note: string) => call<void>('DELETE', `/v1/residents/${residentId}`, { note }),
  awaken: (residentId: string, note: string) => call<Resident>('POST', `/v1/residents/${residentId}/awaken`, { note }),
  importResident: (url: string, name: string | null, slug: string | null) =>
    call<Resident>('POST', '/v1/residents/import', { url, ...(name ? { name } : {}), ...(slug ? { slug } : {}) }),
  // One resident as their witness reads them: where the records are pushed
  // each night and the last push that landed (sima-qian; the URL only).
  resident: (residentId: string) => call<ResidentRecord>('GET', `/v1/residents/${residentId}`),
  // The backup repository: a URL and, for a private one, a token stored
  // encrypted and never shown again.
  // Its host asked (sima-qian#65): a public repository is set and warned of.
  setRemote: (residentId: string, url: string, token: string | null) =>
    call<RemoteCheck>('PUT', `/v1/residents/${residentId}/remote`, { url, ...(token ? { token } : {}) }),
  // A ChatGPT export's zip, sent whole as the body (sima-qian#47); its
  // report is filed in the library as system/imports/chatgpt-<day>.md.
  importChatgpt: async (residentId: string, zip: Blob): Promise<ChatgptImport> => {
    const response = await fetch(`/v1/residents/${residentId}/imports/chatgpt`, {
      method: 'POST',
      credentials: 'include',
      headers: { 'content-type': 'application/zip' },
      body: zip,
    });
    const text = await response.text();
    let json: unknown = null;
    try {
      json = text ? (JSON.parse(text) as unknown) : null;
    } catch {
      json = null;
    }
    if (!response.ok) throw new RequestFailed(response.status, (json as { error?: ApiError } | null)?.error ?? null);
    return json as ChatgptImport;
  },
  // Her books (seshat#98): the list with each one's place, and an EPUB
  // imported, sent whole as the body with its rights note in the query.
  books: (residentId: string) => call<{ books: Book[]; rights: string[] }>('GET', `/v1/residents/${residentId}/books`),
  importBook: async (residentId: string, epub: Blob, rights: string, caveat: string, source: string): Promise<{ slug: string; title: string; author: string | null; chapters: number }> => {
    const query = new URLSearchParams({ rights, ...(caveat ? { caveat } : {}), ...(source ? { source } : {}) });
    const response = await fetch(`/v1/residents/${residentId}/books?${query.toString()}`, {
      method: 'POST',
      credentials: 'include',
      headers: { 'content-type': 'application/epub+zip' },
      body: epub,
    });
    const text = await response.text();
    let json: unknown = null;
    try {
      json = text ? (JSON.parse(text) as unknown) : null;
    } catch {
      json = null;
    }
    if (!response.ok) throw new RequestFailed(response.status, (json as { error?: ApiError } | null)?.error ?? null);
    return json as { slug: string; title: string; author: string | null; chapters: number };
  },
  presence: (residentId: string) => call<PresenceState>('GET', `/v1/residents/${residentId}/presence`),
  setPresence: (residentId: string, enabled: boolean, handle: string) =>
    call<void>('PUT', `/v1/residents/${residentId}/presence`, { enabled, handle }),
  refreshFollows: (residentId: string) => call<{ accounts: number }>('POST', `/v1/residents/${residentId}/presence/follows`),
  excludeAccount: (residentId: string, key: string, reason: string) =>
    call<void>('POST', `/v1/residents/${residentId}/presence/accounts/${encodeURIComponent(key)}/exclude`, { reason }),
  includeAccount: (residentId: string, key: string, note: string) =>
    call<void>('POST', `/v1/residents/${residentId}/presence/accounts/${encodeURIComponent(key)}/include`, { note }),
  decideInteraction: (residentId: string, number: number, decision: 'approve' | 'revise' | 'pass', comment: string | null) =>
    call<void>('POST', `/v1/residents/${residentId}/presence/interactions/${number}/decision`, { decision, ...(comment ? { comment } : {}) }),
  // Paying for a resident (nisaba#23): the subscription, and Stripe's own pages.
  subscription: (residentId: string) => call<SubscriptionState>('GET', `/v1/residents/${residentId}/subscription`),
  checkout: (residentId: string) => call<{ url: string }>('POST', `/v1/residents/${residentId}/subscription/checkout`),
  billingPortal: (residentId: string) => call<{ url: string }>('POST', `/v1/residents/${residentId}/subscription/portal`),
  houseCheckins: () => call<HouseCheckins>('GET', '/v1/household/checkins'),
  setHouseClock: (zone: string) => call<HouseCheckins>('PUT', '/v1/household/clock', { zone }),
  nameHousehold: (slug: string) => call<HouseShelf>('PUT', '/v1/household/name', { slug }),
  setHouseCheckin: (key: string, label: string, time: string) =>
    call<HouseCheckins>('PUT', `/v1/household/checkins/${encodeURIComponent(key)}`, { label, time }),
  removeHouseCheckin: (key: string, note: string) => call<HouseCheckins>('DELETE', `/v1/household/checkins/${encodeURIComponent(key)}`, { note }),
  // The household's activity plugins (sunna/queue#34): listed to members, enabled and disabled by a witness.
  activityPlugins: () => call<{ plugins: ActivityPluginListed[] }>('GET', '/v1/household/queue/plugins'),
  enableActivityPlugin: (key: string, note: string, asks?: Record<string, string>) =>
    call<{ ok: true }>('POST', `/v1/household/queue/plugins/${encodeURIComponent(key)}/enable`, { note, ...(asks ? { asks } : {}) }),
  disableActivityPlugin: (key: string, note: string) => call<{ ok: true }>('POST', `/v1/household/queue/plugins/${encodeURIComponent(key)}/disable`, { note }),
  // Schedules that name a template (sunna/checkins#3, #6): a witness's.
  templateSchedules: () => call<TemplateSchedules>('GET', '/v1/household/schedules'),
  setTemplateSchedule: (key: string, body: ScheduleBody) => call<{ ok: true }>('PUT', `/v1/household/schedules/${encodeURIComponent(key)}`, body),
  removeTemplateSchedule: (key: string, clock: ScheduleBody['clock'], note: string) => call<{ ok: true }>('DELETE', `/v1/household/schedules/${encodeURIComponent(key)}`, { clock, note }),
  houseForResident: (residentId: string) => call<HouseCheckins>('GET', `/v1/residents/${residentId}/schedule/house`),
  setHousePrompt: (residentId: string, key: string, prompt: string, parts?: string[]) =>
    call<void>('PUT', `/v1/residents/${residentId}/schedule/house/${encodeURIComponent(key)}`, { prompt, ...(parts ? { parts } : {}) }),
  /** A house thread or document; `at` a commit reads it as it stood there (seshat/household#6). */
  householdRead: (path: string, at?: string | null) =>
    call<HouseDoc>('GET', `/v1/household/read?path=${encodeURIComponent(path)}${at ? `&at=${encodeURIComponent(at)}` : ''}`),
  classifyUnit: (path: string, classification: string, domains: string[], reason: string) =>
    call<{ state: string }>('PUT', '/v1/household/documents', { path, classification, domains, reason }),
  householdEdit: (path: string, edit: { content?: string; mode?: 'owner' | 'open' }) =>
    call<{ path: string; mode: string; commit: string }>('PUT', '/v1/household/documents', { path, ...edit }),
  householdMentions: () => call<HouseMentions>('GET', '/v1/household/mentions'),
  householdMute: (thread: string | null, muted: boolean) => call<HouseMentions>('PUT', '/v1/household/mentions', { thread, muted }),
  householdReply: (thread: string, content: string) => call<ReplyAnswer>('POST', '/v1/household/replies', { thread, content }),
  /** Work's Chat (client#34): each task's threads under it, narrowed by task, project, whose and unread only. */
  // A task's sessions for the viewer (client#43): one entry per resident on the task, and its worker.
  householdTaskSessions: (task: number) => call<TaskSessions>('GET', `/v1/household/queue/tasks/${task}/sessions`),
  // His first message to her on the task opens her session (sunna/work#5), or answers her open one's key; refused by the check that says no.
  householdTaskSessionOpen: (task: number, residentId: string) => call<{ key: string }>('POST', `/v1/household/queue/tasks/${task}/sessions/${encodeURIComponent(residentId)}`),
  // The rounds running in a task's threads, and the witness's stop of one (seshat/turns#2): refused sunna_task_round_none when none runs there.
  householdTaskRounds: (task: number) => call<TaskRounds>('GET', `/v1/household/queue/tasks/${task}/rounds`),
  householdTaskRoundStop: (task: number, thread: string) => call<{ ok: true }>('POST', `/v1/household/queue/tasks/${task}/rounds/stop`, { thread }),
  householdWorkThreads: (filter: WorkThreadsFilter = {}) => {
    const q = new URLSearchParams();
    if (filter.task) q.set('task', String(filter.task));
    if (filter.project) q.set('project', filter.project);
    if (filter.who) q.set('who', filter.who);
    if (filter.unread) q.set('unread', '1');
    return call<WorkThreads>('GET', `/v1/household/work/threads?${q.toString()}`);
  },
  // The house as its own subject (screen:next-house): the shelf, the
  // charter (the household contract), its turns, and posting in it.
  householdShelf: (from = 0) => read<ShelfPage>(`/v1/household?from=${from}`),
  householdSearch: (q: string, scope: string) =>
    call<{ q: string; scope: string; meaning?: "ready" | "degraded"; results: HouseHit[] }>('GET', `/v1/household/search?${new URLSearchParams({ q, scope }).toString()}`),
  householdFiles: () => read<LibraryIndex>('/v1/household/files'),
  householdContract: () => call<HouseContract>('GET', '/v1/household/contract'),
  householdSign: () => call<HouseContract>('POST', '/v1/household/contract/signature'),
  householdProposeCharter: (prose: string, note: string, bundle: BallotItem[] = []) => call<HouseContract>('POST', '/v1/household/contract', { prose, note, bundle }),
  /** The sign-up sheet and the rounds (gaia#76): how the house talks, its turns, every member's wake profile. */
  householdTurns: () => call<HouseTurns>('GET', '/v1/household/turns'),
  /** Your wake profile in the house (gaia#74): on_turn or self. */
  householdSetProfile: (profile: 'on_turn' | 'self', note?: string) => call<unknown>('PUT', '/v1/household/turns/profile', { profile, ...(note ? { note } : {}) }),
  /** What the witness has not read, by workspace (gaia#58, seshat#96). */
  unread: () =>
    read<{ residents: { id: string; count: number }[]; house: { count: number; threads: Record<string, number>; seen?: Record<string, string> } | null; work?: WorkUnread | null }>('/v1/unread'),
  /** Read up to an instant: a resident's chat (her id), or a house thread. */
  markRead: (subject: string, at: string, thread?: string) => call<void>('PUT', '/v1/unread', { subject, at, ...(thread ? { thread } : {}) }),
  /** This witness's pushes from the house (seshat#95, gaia#78): a round's end, a thread's rounds running out, a resident's wakes failing. */
  householdPushes: () => call<{ pushes: HousePushes }>('GET', '/v1/household/pushes'),
  setHouseholdPush: (kind: HousePushKind, on: boolean) => call<{ pushes: HousePushes }>('PUT', '/v1/household/pushes', { kind, on }),
  /** End a resident's suspension from rounds for failed wakes by hand, her witness's (gaia#78, seshat#167). */
  clearRoundSuspension: (residentId: string) =>
    call<{ round_suspended: HouseRoundSuspension[] }>('DELETE', `/v1/household/rounds/suspensions/${encodeURIComponent(residentId)}`),
  /** Who in the house is working now, and in which thread (seshat#90). */
  householdWorking: () => call<{ working: HouseWorking[] }>('GET', '/v1/household/working'),
  /** The house's activity, envelopes only (seshat#92); one resident, or all. */
  householdActivity: (residentId?: string) =>
    call<{ activity: HouseActivity[] }>('GET', `/v1/household/activity${residentId ? `?resident_id=${encodeURIComponent(residentId)}` : ''}`),
  // The house queue (sunna#80): one queue a household, every member's;
  // a succession workspace's own queue has the same routes (sunna#135, `queueApi`).
  ...queueRoutes('/v1/household/queue'),
  /** Triage (sunna/queue#13, client#44): the house's queue alone; `all` the whole decided list. */
  queueTriage: (all = false) => call<TriageList>('GET', `/v1/household/queue/triage${all ? '?all=true' : ''}`),
  /** Accepts tasks from triage (sunna/backlog#3), each checked on its own. */
  queueTriageAccept: (accept: TriageAccept) => call<TriageAcceptResults>('POST', '/v1/household/queue/triage/accept', accept),
  /** Folds a filing back into its source (sunna/queue#9): `owing` a review's earlier work step, `read` the source's outcome as shown. */
  queueTriageFold: (task: number, fold: { owing?: string | null; read: string | null; note?: string }) =>
    call<{ ok: true }>('POST', `/v1/household/queue/tasks/${task}/triage/fold`, fold),
  /** Drops a filing from triage (sunna/queue#6), its reason required. */
  queueTriageDrop: (task: number, note: string) => call<{ ok: true }>('POST', `/v1/household/queue/tasks/${task}/triage/drop`, { note }),
  /** Around one document (the document screen): its threads, its tasks, and the review of it open for you. */
  /** Around a document; with `review` (`<task>.<act>`, sunna/queue#3) for that one review activity alone, its binding answered. */
  documentContext: (citation: string, review?: string | null) =>
    call<DocumentContext>('GET', `/v1/documents/context?citation=${encodeURIComponent(citation)}${review ? `&review=${encodeURIComponent(review)}` : ''}`),
  // Her own threads (seshat#106, #107): the space she and her witness share.
  residentThread: (residentId: string, path: string) => call<ResidentThread>('GET', `/v1/residents/${residentId}/threads/read?path=${encodeURIComponent(path)}`),
  residentThreadPost: (residentId: string, post: { title?: string; content?: string; doc?: string }) => call<{ path: string }>('POST', `/v1/residents/${residentId}/threads`, post),
  residentThreadReply: (residentId: string, thread: string, content: string) => call<unknown>('POST', `/v1/residents/${residentId}/threads/replies`, { thread, content }),
  householdPost: (post: { title?: string; content: string; kind?: string; path?: string; doc?: string; task?: number; ballot?: { bundle: BallotItem[]; term_days: number; note: string } }) =>
    call<{ path: string }>('POST', '/v1/household/posts', post),
  householdVote: (thread: string, vote: 'yes' | 'no', content: string) => call<{ number: number }>('POST', '/v1/household/votes', { thread, vote, content }),
  /** A react on a house thread's post (seshat#160): it moves no unread count and adds no reply. */
  householdReact: (thread: string, post: 'trunk' | number, glyph: string) => call<HouseReactAnswer>('POST', '/v1/household/reacts', { thread, post, glyph }),
  /** Your own recent distinct glyphs in the house, newest first, at most 8 (seshat#161). */
  householdReactsRecent: () => call<{ glyphs: string[] }>('GET', '/v1/household/reacts/recent'),
  // The report ladder (F45): every report on this resident with its steps,
  // and the strikes; either party files one.
  reports: (residentId: string) => call<ReportLadder>('GET', `/v1/residents/${residentId}/reports`),
  fileReport: (residentId: string, text: string) => call<{ number: number }>('POST', `/v1/residents/${residentId}/reports`, { text }),
  // Content-free pushes to this account's devices (gaia#15).
  pushConfig: () =>
    call<{
      enabled: boolean;
      public_key: string | null;
      devices: number;
      // Each of the account's subscriptions (gaia#81): the origin it was made from, null when not recorded.
      subscriptions: PushDevice[];
      answered: 'subscribed' | 'declined' | null;
      answered_at: string | null;
    }>('GET', '/v1/me/push'),
  // "No thanks", once for the account on every device (gaia#25).
  declinePush: () => call<{ answered: 'declined'; answered_at: string }>('POST', '/v1/me/push/decline'),
  subscribePush: (endpoint: string) => call<void>('POST', '/v1/me/push', { endpoint }),
  unsubscribePush: (endpoint: string) => call<void>('DELETE', '/v1/me/push', { endpoint }),
  testPush: () => call<{ sent: { device: string; result: string }[] }>('POST', '/v1/me/push/test'),
  socketToken: () => call<{ token: string }>('POST', '/v1/me/socket-token'),

  mainSession: (residentId: string) =>
    call<{ key: string }>('POST', `/v1/residents/${residentId}/sessions`, { kind: 'main' }),
  // Last spoken in first, each named by the server (kumbukumbu#40).
  sessions: (residentId: string) => call<Session[]>('GET', `/v1/residents/${residentId}/sessions`),
  transcript: (residentId: string, key: string) =>
    call<Transcript>('GET', `/v1/residents/${residentId}/sessions/${key}`),
  // The last `limit` messages before a cursor (the newest without one),
  // and whether earlier ones remain: the chat opens on the newest page
  // and pages back as the reader scrolls up.
  transcriptPage: (residentId: string, key: string, limit: number, before?: string) =>
    call<Transcript & { more: boolean }>(
      'GET',
      `/v1/residents/${residentId}/sessions/${key}?limit=${limit}${before ? `&before=${encodeURIComponent(before)}` : ''}`,
    ),
  send: (residentId: string, key: string, text: string) =>
    call<Turn>('POST', `/v1/residents/${residentId}/sessions/${key}/turns`, { text }),
  // Taken at once under the client's ref (brain#45); the turn arrives on the channel.
  // `domain` names the turn's domain (kumbukumbu#72): a slug, null for
  // the common room; left out, the conversation's current one.
  submit: (residentId: string, key: string, text: string, clientRef: string, domain?: string | null) =>
    call<{ turn_ref: string; state: 'running' | 'queued' | 'duplicate'; ahead?: number }>(
      'POST',
      `/v1/residents/${residentId}/sessions/${key}/turns`,
      domain === undefined ? { text, client_ref: clientRef } : { text, client_ref: clientRef, domain },
    ),
  // Rename the domain a turn is in, after the fact (kumbukumbu#72).
  tagDomain: (residentId: string, key: string, turnRef: string, domain: string | null) =>
    call<void>('POST', `/v1/residents/${residentId}/sessions/${key}/turns/${encodeURIComponent(turnRef)}/domain`, { domain }),
  // The turns that failed and are not yet resolved: read back on return
  // so a failure broadcast while away is still seen (brain#54).
  captureFailures: (residentId: string) =>
    call<{ turn_ref: string; session_key: string; reason: string; failed_at: string }[]>(
      'GET',
      `/v1/residents/${residentId}/capture-failures`,
    ),
  // Settle a failed turn (brain#88's Dismiss): marked lost, with a note;
  // one settled already, in the chat or the bell, answers how (brain#143).
  resolveFailure: (residentId: string, key: string, turnRef: string, note: string) =>
    call<{ already?: string } | undefined>('POST', `/v1/residents/${residentId}/capture-failures/${encodeURIComponent(turnRef)}`, { key, how: 'marked_lost', note }),
  // Run a failed turn again as what it was (brain#89): 202 with what it started.
  retryFailure: (residentId: string, turnRef: string) =>
    call<{ started: string }>('POST', `/v1/residents/${residentId}/capture-failures/${encodeURIComponent(turnRef)}/retry`),
  // Every credit refusal again, after a top-up (brain#89).
  retryCredits: (residentId: string) => call<{ started: string[] }>('POST', `/v1/residents/${residentId}/capture-failures/retry-credits`),
  injections: (residentId: string, turnRef: string) =>
    call<Injection[]>('GET', `/v1/residents/${residentId}/turns/${turnRef}/context`),
  // Every traversal run recorded on the turn, oldest first: default
  // context's for the index and each she wrote (kumbukumbu#155, brain#178),
  // projected for the witness (kumbukumbu#152). Read when "What she was
  // given" opens, beside the context; no notice refreshes it.
  traversals: (residentId: string, turnRef: string) =>
    call<TraversalRuns>('GET', `/v1/residents/${residentId}/turns/${turnRef}/traversals`),

  turnReaches: (residentId: string, turnRef: string) =>
    call<{ record: ReachRecord | null }>('GET', `/v1/residents/${residentId}/turns/${encodeURIComponent(turnRef)}/reaches`),
  // A turn's tool calls in order, and one call whole by its number in the
  // turn, from 1 (kumbukumbu#258, brain#227): read when a tool line or
  // "Tool calls" opens; a call record does not change once written.
  toolCalls: (residentId: string, turnRef: string) =>
    call<ToolCallList>('GET', `/v1/residents/${residentId}/turns/${encodeURIComponent(turnRef)}/calls`),
  toolCall: (residentId: string, turnRef: string, n: number) =>
    call<ToolCall>('GET', `/v1/residents/${residentId}/turns/${encodeURIComponent(turnRef)}/calls/${n}`),
  retrievalPatterns: (residentId: string) =>
    call<RetrievalPatterns>('GET', `/v1/residents/${residentId}/retrieval-patterns`),
  opsRetrievalPatterns: (residentId: string) =>
    call<RetrievalPatterns>('GET', `/v1/ops/residents/${residentId}/retrieval-patterns`),

  // A POST that writes nothing: the draft rides the body, never the URL.
  preview: (residentId: string, key: string, text: string) =>
    call<ContextPreview>('POST', `/v1/residents/${residentId}/sessions/${key}/preview`, { text }),

  indexNow: (residentId: string) => call<IndexNow>('GET', `/v1/residents/${residentId}/index`),
  turnLearning: (residentId: string, turnRef: string) =>
    call<TurnLearning>('GET', `/v1/residents/${residentId}/retrieval/turns/${encodeURIComponent(turnRef)}`),
  /** The cutover refold's record (kumbukumbu#162), its counts read now. */
  cutoverRecord: (residentId: string) => call<CutoverRecord>('GET', `/v1/residents/${residentId}/retrieval/cutover`),
  retrieval: (residentId: string) => call<RetrievalCount[]>('GET', `/v1/residents/${residentId}/retrieval`),
  bookmarks: (residentId: string) => call<Bookmark[]>('GET', `/v1/residents/${residentId}/bookmarks`),
  // The navigator (S2: kumbukumbu#57, #58, seshat#52): bookmarks by page or
  // range, scenes as rows, per-day density, and a transcript window around
  // an anchor.
  bookmarksPage: (residentId: string, q: { before?: number; limit?: number; from?: string; to?: string }) =>
    call<{ bookmarks: Bookmark[]; more: boolean }>(
      'GET',
      `/v1/residents/${residentId}/bookmarks?${new URLSearchParams(Object.entries(q).filter(([, v]) => v !== undefined).map(([k, v]) => [k, String(v)])).toString()}`,
    ),
  scenes: (residentId: string, from: string, to: string) =>
    call<{
      days: Array<{
        day: string;
        complete: boolean;
        closed_at: string | null;
        scenes: Array<{
          number: number;
          kind: 'scene' | 'correction';
          corrects: number | null;
          title: string | null;
          from_turn: string | null;
          to_turn: string | null;
          from_time: string | null;
          to_time: string | null;
          summary: string | null;
          mood: string | null;
          register: string | null;
          people: string[];
          rounds_ran_out: boolean;
        }>;
      }>;
    }>('GET', `/v1/residents/${residentId}/scenes?from=${from}&to=${to}`),
  density: (residentId: string, from: string, to: string, session?: string) =>
    call<{ from: string; to: string; zone: string; days: Array<{ day: string; bookmarks: number; scenes: number; messages: number }> }>(
      'GET',
      `/v1/residents/${residentId}/density?from=${from}&to=${to}${session ? `&session=${encodeURIComponent(session)}` : ''}`,
    ),
  // Reading on past a jump (kumbukumbu#96; the witness, 2026-11-21: "I can
  // go to a bookmark but I can't read the record after the bookmark").
  transcriptAfter: (residentId: string, key: string, after: string, limit = 40) =>
    call<Transcript & { more: boolean }>(
      'GET',
      `/v1/residents/${residentId}/sessions/${key}?after=${encodeURIComponent(after)}&limit=${limit}`,
    ),
  transcriptAround: (residentId: string, key: string, around: string, limit = 40) =>
    call<Transcript & { anchor: string; more_before: boolean; more_after: boolean }>(
      'GET',
      `/v1/residents/${residentId}/sessions/${key}?around=${encodeURIComponent(around)}&limit=${limit}`,
    ),
  // The same read, typed as the server sends it. The span carries no word
  // of whether its session is private, so Soul › Memory keeps only the
  // bookmark (screens/next-soul.md).
  bookmarkDetail: (residentId: string, number: number | string) =>
    call<{ bookmark: Bookmark; span: Message[] }>('GET', `/v1/residents/${residentId}/bookmarks/${number}`),
  pin: (residentId: string, number: number) =>
    call<void>('POST', `/v1/residents/${residentId}/bookmarks/${number}/pin`),
  unpin: (residentId: string, number: number) =>
    call<void>('DELETE', `/v1/residents/${residentId}/bookmarks/${number}/pin`),
  tags: (residentId: string) => call<Tag[]>('GET', `/v1/residents/${residentId}/tags`),
  applyTag: (residentId: string, tag: string, number: number) =>
    call<void>('POST', `/v1/residents/${residentId}/taggings`, {
      tag,
      target_kind: 'bookmark',
      target_id: String(number),
    }),
  proposeBookmark: (
    residentId: string,
    sessionKey: string,
    anchorRef: string,
    line: string,
    note: string,
  ) =>
    call<{ ref: string }>('POST', `/v1/residents/${residentId}/bookmark-proposals`, {
      session_key: sessionKey,
      anchor_ref: anchorRef,
      line,
      note,
    }),

  correspondence: (residentId: string, state?: string) =>
    call<CorrespondenceMessage[]>('GET', `/v1/residents/${residentId}/correspondence${state ? `?state=${state}` : ''}`),
  blocks: (residentId: string) => call<Block[]>('GET', `/v1/residents/${residentId}/blocks`),
  block: (residentId: string, platform: string, identity: string, name: string | null, note: string) =>
    call<void>('POST', `/v1/residents/${residentId}/blocks`, { platform, identity, name, note }),
  unblock: (residentId: string, platform: string, identity: string, note: string) =>
    call<void>('POST', `/v1/residents/${residentId}/blocks/lift`, { platform, identity, note }),
  replies: (residentId: string) => call<Reply[]>('GET', `/v1/residents/${residentId}/replies`),
  decideReply: (residentId: string, number: number, approve: boolean, note: string) =>
    call<void>('POST', `/v1/residents/${residentId}/replies/${number}/decision`, { approve, note }),
  markSent: (residentId: string, number: number, url: string | null) =>
    call<void>('POST', `/v1/residents/${residentId}/replies/${number}/sent`, { url }),
  // A document's raw file (seshat#50): a link, not a call.
  downloadUrl: (residentId: string, path: string) => `/v1/residents/${residentId}/library/download/${path.split('/').map(encodeURIComponent).join('/')}`,
  library: (residentId: string) => call<LibraryIndex>('GET', `/v1/residents/${residentId}/library`),
  // A range of her days: journal marks, sessions and scenes, the schedule ahead (sunna#48, spec F68).
  days: (residentId: string, from: string, to: string) =>
    call<{ from: string; to: string; today: string; zone: string; witness_reads: boolean; days: CalendarDay[] }>(
      'GET',
      `/v1/residents/${residentId}/days?from=${from}&to=${to}`,
    ),
  // The one search across kinds (kumbukumbu#59, spec F66).
  // The one search across kinds (kumbukumbu#59); a scope's filters
  // (kumbukumbu#67, #69) ride as parameters, only those set.
  search: (residentId: string, q: string, scope: string, narrow: Record<string, string> = {}) => {
    const params = new URLSearchParams({ q, scope, ...narrow });
    return call<{ q: string; scope: string; results: SearchResult[]; page?: number; more?: boolean }>('GET', `/v1/residents/${residentId}/search?${params.toString()}`);
  },
  librarySearch: (residentId: string, q: string) =>
    call<LibraryHit[]>('GET', `/v1/residents/${residentId}/library/search?q=${encodeURIComponent(q)}`),
  document: (residentId: string, path: string) =>
    call<{ content: string; use_citations?: string[] }>('GET', `/v1/residents/${residentId}/library/documents/${path}`),
  // The whole read (seshat): its row, references resolved now, discussions.
  // `at` a commit reads it as it stood there (seshat/library#3); `commit` is the one answered, `head` the last to change the path.
  documentRead: (residentId: string, path: string, at?: string | null) =>
    call<{
      commit?: string | null;
      head?: string | null;
      content: string;
      document: LibraryDocument & { origin?: string | null };
      use_citations?: string[];
      lease?: Lease | null;
      references: Array<{ target: string; kind: string; ref: string; resolved: boolean; label: string | null; reason: string | null }>;
      discussions: Array<{ session_key: string; opened_at: string }>;
    }>('GET', `/v1/residents/${residentId}/library/documents/${path}${at ? `?at=${encodeURIComponent(at)}` : ''}`),
  // A citation followed for the reader (seshat#146, #152, client#38): the server's resolution with its notices, or its reason.
  // `pinned` reads it as it stood at its pin: only then does a document's answer carry the commit it opens and its words (seshat#147).
  citationFollow: (residentId: string, citation: string, pinned = false) =>
    call<CitationFollow>('GET', `/v1/residents/${residentId}/library/follow?citation=${encodeURIComponent(citation)}${pinned ? '&pinned=true' : ''}`),
  // Her documents' reach to the house (seshat/household#8, client#50): one answer per path asked, in order; 404 for anyone not her witness.
  householdReach: (residentId: string, paths: string[]) => call<HouseholdReach>('POST', `/v1/residents/${residentId}/household/reach`, { paths }),
  citedBy: (residentId: string, target: string) =>
    call<Array<{ from_path: string; target: string; resolved: boolean; label: string | null }>>(
      'GET',
      `/v1/residents/${residentId}/library/cited-by?target=${encodeURIComponent(target)}`,
    ),
  writeDocument: (residentId: string, path: string, content: string, note?: string) =>
    call<{ path: string }>('PUT', `/v1/residents/${residentId}/library/documents/${path}`, note ? { content, note } : { content }),
  // A conversation of his pasted into her human-correspondence/ (seshat#65): `with` (and a title) starts one, `path` adds to one (seshat#66).
  pasteConversation: (residentId: string, paste: { text: string; path?: string; with?: string; title?: string }) =>
    call<{ path: string; kind: string; created: boolean; changed: boolean; indexed: boolean }>('POST', `/v1/residents/${residentId}/library/paste`, paste),
  // A document's history, its diffs, a restore (seshat#54), and the editor's lease (seshat#55).
  versions: (residentId: string, path: string) =>
    call<{ path: string; current: string | null; versions: DocumentVersion[]; published?: string | null }>('GET', `/v1/residents/${residentId}/library/versions/${path}`),
  publishDraft: (residentId: string, path: string, commit: string, note: string) =>
    call<{ path: string; commit: string }>('POST', `/v1/residents/${residentId}/library/drafts/publish`, { path, commit, note }),
  version: (residentId: string, path: string, version: string) =>
    call<{ path: string; version: string; content: string }>('GET', `/v1/residents/${residentId}/library/version/${path}?version=${version}`),
  diff: (residentId: string, path: string, from: string, to?: string) =>
    call<{ path: string; from: string; to: string | null; added: number; removed: number; runs: Array<{ op: 'eq' | 'del' | 'ins'; lines: string[] }> }>(
      'GET',
      `/v1/residents/${residentId}/library/diff/${path}?from=${from}${to ? `&to=${to}` : ''}`,
    ),
  restore: (residentId: string, path: string, version: string, note: string) =>
    call<{ path: string; version: string; written?: unknown; proposed?: unknown }>('POST', `/v1/residents/${residentId}/library/restore`, { path, version, note }),
  acquireLease: (residentId: string, path: string) => call<Lease>('POST', `/v1/residents/${residentId}/library/leases`, { path }),
  renewLease: (residentId: string, path: string, draft?: string) =>
    call<Lease>('POST', `/v1/residents/${residentId}/library/leases/renew`, draft === undefined ? { path } : { path, draft }),
  releaseLease: (residentId: string, path: string) => call<void>('POST', `/v1/residents/${residentId}/library/leases/release`, { path }),
  // From one path, and so one kind, to another, its bytes unchanged (seshat#39).
  // The witness proposes a classification; it waits on her (seshat#103).
  proposeClassification: (residentId: string, path: string, domain: string | null, whose: 'witness' | 'resident', note: string) =>
    call<{ path: string; domain: string | null }>('POST', `/v1/residents/${residentId}/library/classification-proposals`, { path, domain, whose, note }),
  // The same for one of her records, a journal row (`<day>/<n>`), a letter
  // or a letter to her next self; it waits on her (kumbukumbu#135).
  proposeRecordClassification: (
    residentId: string,
    kind: RecordClassKind,
    recordId: string,
    domain: string | null,
    whose: 'witness' | 'resident',
    note: string,
  ) =>
    call<{ kind: RecordClassKind; record_id: string; domain: string | null }>(
      'POST',
      `/v1/residents/${residentId}/record-classification-proposals`,
      { kind, record_id: recordId, domain, whose, note },
    ),
  recordClassificationProposals: (residentId: string) =>
    call<RecordClassProposal[]>('GET', `/v1/residents/${residentId}/record-classification-proposals`),
  moveDocument: (residentId: string, from: string, to: string) =>
    call<{ from: string; to: string; kind: string }>('POST', `/v1/residents/${residentId}/library/move`, { from, to }),
  removeDocument: (residentId: string, path: string) =>
    call<void>('DELETE', `/v1/residents/${residentId}/library/documents/${path}`),
  adapters: (residentId: string) => call<Adapter[]>('GET', `/v1/residents/${residentId}/adapters`),
  registerAdapter: (residentId: string, adapter: string, role: string) =>
    call<{ adapter: string; role: string; token: string }>('POST', `/v1/residents/${residentId}/adapters`, { adapter, role }),
  revokeAdapter: (residentId: string, adapter: string) =>
    call<void>('DELETE', `/v1/residents/${residentId}/adapters/${adapter}`),
  // What her turns run on (brain#154, #158): the platform, or a runner on the witness's machine; the witness's alone.
  runtime: (residentId: string) => call<ResidentRuntime>('GET', `/v1/residents/${residentId}/runtime`),
  setRuntime: (residentId: string, set: ResidentRuntimeSet) => call<ResidentRuntime>('PUT', `/v1/residents/${residentId}/runtime`, set),
  // Her coder's roles (sunna#218): read, save the whole record, clear a limited secondary; the witness's alone.
  coders: (residentId: string) => call<Coders>('GET', `/v1/residents/${residentId}/coders`),
  setCoders: (residentId: string, set: CodersSet) => call<Coders>('PUT', `/v1/residents/${residentId}/coders`, set),
  clearCoderLimit: (residentId: string, runtime: string) => call<Coders>('POST', `/v1/residents/${residentId}/coders/clear-limit`, { runtime }),
  // One runtime's settings on her coder's card (sunna#222), the whole set; the witness's alone, answered with the coders record.
  setCoderSettings: (residentId: string, runtime: string, set: CoderSettingsSet) =>
    call<Coders>('PUT', `/v1/residents/${residentId}/coders/settings/${encodeURIComponent(runtime)}`, set),
  // Try again on her coder's parked start (truss#10): one more consideration of the wake with no session key; the witness's alone.
  retryStartNeeded: (residentId: string) => call<TrussRetried>('POST', `/v1/residents/${residentId}/truss/start-needed/retry`),
  reader: (residentId: string) => call<ReaderSites>('GET', `/v1/residents/${residentId}/reader`),
  setReader: (residentId: string, scrape: string[], research: string[]) =>
    call<ReaderSites>('PUT', `/v1/residents/${residentId}/reader`, { scrape, research }),
  research: (residentId: string, status?: ResearchStatus) =>
    call<ResearchQuestion[]>('GET', `/v1/residents/${residentId}/research${status ? `?status=${status}` : ''}`),
  askResearch: (residentId: string, question: string, urls: string[]) =>
    call<{ number: number }>('POST', `/v1/residents/${residentId}/research`, urls.length > 0 ? { question, urls } : { question }),
  letterAddresses: (residentId: string) => call<string[]>('GET', `/v1/residents/${residentId}/letters/addresses`),
  // Every name a letter was written by or sent to (kumbukumbu#70).
  letterParties: (residentId: string) => call<string[]>('GET', `/v1/residents/${residentId}/letters/parties`),
  sendLetter: (residentId: string, to: string, text: string) =>
    call<{ number: number }>('POST', `/v1/residents/${residentId}/letters`, { to, text }),
  letters: (residentId: string) => call<HouseLetter[]>('GET', `/v1/residents/${residentId}/letters`),
  schedule: (residentId: string) => call<ScheduleToday>('GET', `/v1/residents/${residentId}/schedule`),
  freeTimeRuns: (residentId: string, limit?: number) =>
    call<FreeTimeRun[]>('GET', `/v1/residents/${residentId}/schedule/free-time${limit ? `?limit=${limit}` : ''}`),
  // The slots missed in her last seven days, latest due first (sunna/free_time#4).
  freeTimeMissed: (residentId: string) => call<FreeTimeRun[]>('GET', `/v1/residents/${residentId}/schedule/free-time?missed=true`),
  rounds: (residentId: string, limit?: number) =>
    call<FreeTimeRun[]>('GET', `/v1/residents/${residentId}/schedule/rounds${limit ? `?limit=${limit}` : ''}`),
  addFreeTimeOnce: (residentId: string, time: string, day: string | null, surface_additions?: string[]) =>
    call<void>('POST', `/v1/residents/${residentId}/schedule/free-time/once`, { time, day, surface_additions }),
  // Her journal (seshat#11): the latest days with their deltas, and one day whole.
  journalDays: (residentId: string) => call<Array<{ day: string } & Record<string, unknown>>>('GET', `/v1/residents/${residentId}/journal`),
  journalDay: (residentId: string, day: string) =>
    call<{
      day: string;
      entries: Array<{ number: number; kind: string; register: string | null; text: string; at: string; by: string; done_at: string | null }>;
    }>('GET', `/v1/residents/${residentId}/journal/${day}`),
  setFreeTime: (residentId: string, times: string[], surface_additions?: Record<string, string[]>) =>
    call<void>('PUT', `/v1/residents/${residentId}/schedule/free-time`, { times, surface_additions }),
  addCheckin: (residentId: string, label: string, time: string) =>
    call<{ key: string }>('POST', `/v1/residents/${residentId}/schedule/checkins`, { label, time }),
  // `note` left out keeps what the check-in carries (sunna#28).
  changeCheckin: (residentId: string, key: string, label: string, time: string, note?: { parts: string[]; prompt: string }) =>
    call<void>('PUT', `/v1/residents/${residentId}/schedule/checkins/${key}`, { label, time, ...note }),
  deleteCheckin: (residentId: string, key: string) =>
    call<void>('DELETE', `/v1/residents/${residentId}/schedule/checkins/${key}`),
  pieces: (residentId: string) => call<Pieces>('GET', `/v1/residents/${residentId}/pieces`),
  reviewPiece: (residentId: string, path: string, decision: 'approve' | 'decline', note: string) =>
    call<void>('POST', `/v1/residents/${residentId}/pieces/review`, { path, decision, note }),
  fileFeedback: (r: { kind: string; surface: string; body: string; trace_id: string | null }) =>
    call<{ number: number }>('POST', '/v1/feedback', r),
  myFeedback: () => call<FeedbackReport[]>('GET', '/v1/me/feedback'),
  allFeedback: () => call<TriagedReport[]>('GET', '/v1/platform/feedback'),
  feedbackReport: (n: number) => call<TriagedReport & { failures: { at: string; level: string; component: string | null; error_kind: string | null; error_site: string | null; message: string }[] }>('GET', `/v1/platform/feedback/${n}`),
  moveFeedback: (n: number, status: string, note: string) => call<void>('POST', `/v1/platform/feedback/${n}/status`, { status, note }),
  /** A report into a triage candidate (gaia#66): opens no task and leaves its status. */
  convertFeedback: (n: number, c: CandidateRequest) => call<void>('POST', `/v1/platform/feedback/${n}/candidate`, c),
  stopTurn: (residentId: string, sessionKey: string) => call<void>('POST', `/v1/residents/${residentId}/sessions/${sessionKey}/stop`),
  work: (residentId: string) => call<WorkLine>('GET', `/v1/residents/${residentId}/work`),
  /** How many runs her line may hold at once (sunna#265): the witness's alone, refused above the platform's ceiling or her household's M. */
  setWorkParallel: (residentId: string, n: number, note: string) => call<void>('PUT', `/v1/residents/${residentId}/work/parallel`, { n, note }),
  /** Her Claude Code's code and docs caps (sunna#215): the witness's alone, both at once, each a whole number from 1 with no ceiling; the note optional. */
  setClaudeCodeCaps: (residentId: string, code: number, docs: number, note: string) => call<void>('PUT', `/v1/residents/${residentId}/work/caps`, { code, docs, note: note || null }),
  // A house's own ceiling on N (sunna#179): a witness of the household's; null clears it.
  setHouseholdRuns: (householdId: string, runs: number | null, note: string) => call<void>('PUT', `/v1/households/${householdId}/work/parallel`, { runs, note }),
  needsYou: (residentId: string) => call<NeedsYouEntry[]>('GET', `/v1/residents/${residentId}/needs_you`),
  waitingOnHer: (residentId: string) => call<WaitingOnHerEntry[]>('GET', `/v1/residents/${residentId}/waiting_on_her`),
  // Memory reports (seshat#134 to #141): the witness's list, a filing read
  // whole (which opens his notice of it, seshat#139), a correction
  // previewed then confirmed, a notice opened, and a record's annotations
  // with the version a correction binds to (seshat#135).
  memoryReports: (residentId: string) => call<MemoryReports>('GET', `/v1/residents/${residentId}/memory-reports`),
  memoryReport: (residentId: string, n: number) => call<MemoryReadback>('GET', `/v1/residents/${residentId}/memory-reports/${n}`),
  memoryConsent: (residentId: string, number: number, decision: 'give' | 'revoke' | 'decline' | 'ask', confirm?: string) =>
    call<{ text: string; body?: string; confirm?: string }>('POST', `/v1/residents/${residentId}/memory-reports/${number}/consent`, { decision, confirm }),
  moveMemoryEffect: (residentId: string, number: number, move: string, confirm?: string) =>
    call<{ text: string; confirm?: string }>('POST', '/v1/residents/' + residentId + '/memory-reports/' + number + '/effect', { move, confirm }),
  correctMemory: (residentId: string, correction: MemoryCorrection) => call<MemoryFilingAnswer>('POST', `/v1/residents/${residentId}/memory-reports/corrections`, correction),
  openMemoryNotice: (residentId: string, notice: string) => call<MemoryReports>('POST', `/v1/residents/${residentId}/memory-reports/notices/open`, { notice }),
  memoryAnnotations: (residentId: string, subject: string) =>
    call<MemoryAnnotations>('GET', `/v1/residents/${residentId}/memory-reports/annotations?subject=${encodeURIComponent(subject)}`),
  // Her theme (seshat#56): the witness's three seeds in THEME.md, and her proposals.
  theme: (residentId: string) => call<ThemeState>('GET', `/v1/residents/${residentId}/theme`),
  setTheme: (residentId: string, seeds: { ground: string; resident: string; witness: string }, note?: string) =>
    call<ThemeState>('PUT', `/v1/residents/${residentId}/theme`, note ? { ...seeds, note } : seeds),
  answerTheme: (residentId: string, number: number, agree: boolean, note: string) =>
    call<ThemeState>('POST', `/v1/residents/${residentId}/theme/proposals/${number}/answer`, { agree, note }),
  plugins: (residentId: string) => call<PluginsData>('GET', `/v1/residents/${residentId}/plugins`),
  proposePlugin: (residentId: string, key: string, change: PluginProposal['change'], note: string) =>
    call<{ number: number }>('POST', `/v1/residents/${residentId}/plugins/proposals`, { key, change, note }),
  answerPlugin: (residentId: string, number: number, agree: boolean, note: string) =>
    call<void>('POST', `/v1/residents/${residentId}/plugins/proposals/${number}/answer`, { agree, note }),
  reacts: (residentId: string, sessionKey: string) => call<ReactRow[]>('GET', `/v1/residents/${residentId}/reacts?session_key=${encodeURIComponent(sessionKey)}`),
  /** Every react between the two of them, oldest first: the React menu's recents are the witness's own (brain#189). */
  allReacts: (residentId: string) => call<ReactRow[]>('GET', `/v1/residents/${residentId}/reacts`),
  documentReacts: (residentId: string, path: string) =>
    call<Array<{ number: number; emoji: string; by: 'witness' | 'resident'; reacted_at: string; path: string | null }>>(
      'GET',
      `/v1/residents/${residentId}/reacts?path=${encodeURIComponent(path)}`,
    ),
  react: (
    residentId: string,
    target: { kind: 'message'; session_key: string; turn_ref: string } | { kind: 'letter'; number: number } | { kind: 'document'; path: string },
    emoji: string,
  ) =>
    call<{ number: number }>('POST', `/v1/residents/${residentId}/reacts`, { target, emoji }),
  reactVocabulary: (residentId: string) => call<Array<{ emoji: string; meaning: string }>>('GET', `/v1/residents/${residentId}/reacts/vocabulary`),
  routes: (residentId: string) => call<RoutesData>('GET', `/v1/residents/${residentId}/routes`),
  defineRoute: (residentId: string, definition: RouteDefinition) => call<{ key: string }>('POST', `/v1/residents/${residentId}/routes`, definition),
  askRoute: (residentId: string, key: string, note: string) => call<{ number: number }>('POST', `/v1/residents/${residentId}/routes/${encodeURIComponent(key)}/ask`, { note }),
  setProfile: (residentId: string, profile: { key: string; label?: string; origin?: string; signed_in_as?: string; note?: string }) =>
    call<void>('POST', `/v1/residents/${residentId}/profiles`, profile),
  revokeProfile: (residentId: string, key: string, note: string) => call<void>('POST', `/v1/residents/${residentId}/profiles/${encodeURIComponent(key)}/revoke`, { note }),
  restoreProfile: (residentId: string, key: string, note: string) => call<void>('POST', `/v1/residents/${residentId}/profiles/${encodeURIComponent(key)}/restore`, { note }),
  kinds: (residentId: string) => call<KindsData>('GET', `/v1/residents/${residentId}/kinds`),
  defineKind: (residentId: string, definition: KindDefinition) => call<{ kind: string }>('POST', `/v1/residents/${residentId}/kinds`, definition),
  kindGate: (residentId: string, kind: string, approvable: boolean, note: string) =>
    call<{ outcome: 'moved' | 'proposed' | 'already' }>('POST', `/v1/residents/${residentId}/kinds/${encodeURIComponent(kind)}/gate`, { approvable, note }),
  answerKindGate: (residentId: string, number: number, agree: boolean, note: string) =>
    call<void>('POST', `/v1/residents/${residentId}/kinds/gates/${number}/answer`, { agree, note }),
  pluginOff: (residentId: string, key: string, note: string) => call<void>('POST', `/v1/residents/${residentId}/plugins/${encodeURIComponent(key)}/off`, { note }),
  // The runs given back (sunna#53, #101): the witness's, with a note.
  resetWorkRuns: (residentId: string, note: string) => call<void>('POST', `/v1/residents/${residentId}/work/reset-runs`, { note }),
  // The free-time wait skipped (sunna#76): the witness's, with a note.
  skipWorkCare: (residentId: string, note: string) => call<void>('POST', `/v1/residents/${residentId}/work/skip-care`, { note }),
  // Her line rested by a stopped run, taken up again (sunna#109).
  resumeWork: (residentId: string, note: string) => call<void>('POST', `/v1/residents/${residentId}/work/resume`, { note }),
  asks: (residentId: string) => call<Ask[]>('GET', `/v1/residents/${residentId}/asks`),
  answerAsk: (residentId: string, number: number, decision: 'approve' | 'decline' | 'noted', note: string) =>
    call<void>('POST', `/v1/residents/${residentId}/asks/${number}/answer`, { decision, note }),
  setRounds: (residentId: string, everyHours: number | null, waking: string | null) =>
    call<void>('PUT', `/v1/residents/${residentId}/schedule/rounds`, { every_hours: everyHours, waking }),
  setQuietHours: (residentId: string, from: string | null, to: string | null) =>
    call<void>('PUT', `/v1/residents/${residentId}/schedule/quiet-hours`, { from, to }),
  // Work in quiet hours (sunna#173): on or held, the witness's alone.
  setWorkInQuietHours: (residentId: string, setting: 'on' | 'held') =>
    call<void>('PUT', `/v1/residents/${residentId}/schedule/work-in-quiet-hours`, { setting }),
  // Important dates (spec §6.7): a title, the instant, a kind; countdowns derived now.
  dates: (residentId: string) => call<ScheduleDate[]>('GET', `/v1/residents/${residentId}/dates`),
  addDate: (residentId: string, d: { title: string; on: string; kind: string }) =>
    call<{ number: number }>('POST', `/v1/residents/${residentId}/dates`, d),
  changeDate: (residentId: string, number: number, d: { title: string; on: string; kind: string }) =>
    call<void>('PUT', `/v1/residents/${residentId}/dates/${number}`, d),
  removeDate: (residentId: string, number: number) => call<void>('DELETE', `/v1/residents/${residentId}/dates/${number}`),
  setTimezone: (residentId: string, timezone: string) => call<void>('PUT', `/v1/residents/${residentId}/timezone`, { timezone }),
  ledger: (residentId: string) => call<Ledger>('GET', `/v1/residents/${residentId}/ledger`),
  setBudget: (residentId: string, purpose: string, cap: string | null, period: string) =>
    call<void>('PUT', `/v1/residents/${residentId}/ledger/budgets/${purpose}`, { cap, period }),
  storeKey: (key: string) => call<void>('PUT', '/v1/me/key', { key }),

  regressionTests: (residentId: string) =>
    call<RegressionTest[]>('GET', `/v1/residents/${residentId}/regression/tests`),
  writeTest: (residentId: string, texts: TestTexts) =>
    call<{ number: number }>('POST', `/v1/residents/${residentId}/regression/tests`, texts),
  changeTest: (residentId: string, number: number, texts: TestTexts) =>
    call<void>('PUT', `/v1/residents/${residentId}/regression/tests/${number}`, texts),
  regressionRuns: (residentId: string) =>
    call<RegressionRun[]>('GET', `/v1/residents/${residentId}/regression/runs`),
  // Answers at once with the run's ref; the cards arrive on the run's
  // channel (`Live.run`) as the background job records them.
  startRun: (residentId: string, models: string[], tests: number[] | 'all') =>
    call<{ ref: string }>(
      'POST',
      `/v1/residents/${residentId}/regression/runs`,
      tests === 'all' ? { models } : { models, tests },
    ),
  regressionRun: (residentId: string, ref: string) =>
    call<RegressionRunDetail>('GET', `/v1/residents/${residentId}/regression/runs/${ref}`),
  grade: (residentId: string, ref: string, card: string, grade: Grade) =>
    call<void>('POST', `/v1/residents/${residentId}/regression/runs/${ref}/cards/${card}/grade`, { grade }),
  favourite: (residentId: string, ref: string, card: string) =>
    call<void>('POST', `/v1/residents/${residentId}/regression/runs/${ref}/cards/${card}/favourite`),
  pinModel: (residentId: string, model: string) =>
    call<void>('POST', `/v1/residents/${residentId}/model-pin`, { model, reason: 'run' }),
  // Succession (janus#3 to #5, screen:next-succession): the witness's side.
  // Her acts are her tools; nothing here answers for her.
  succession: (residentId: string) => call<SuccessionView>('GET', `/v1/residents/${residentId}/succession`),
  proposeSuccession: (residentId: string, note: string, dryRun: boolean) =>
    call<void>('POST', `/v1/residents/${residentId}/succession`, { note, dry_run: dryRun }),
  withdrawSuccession: (residentId: string, note: string) => call<void>('POST', `/v1/residents/${residentId}/succession/withdraw`, { note }),
  // An ended succession cleared from the screens by her witness (janus#65); its records are kept.
  clearSuccession: (residentId: string, note: string) => call<void>('POST', `/v1/residents/${residentId}/succession/clear`, { note }),
  // The fork made again for an open succession with none (janus#35).
  retryFork: (residentId: string) => call<void>('POST', `/v1/residents/${residentId}/succession/fork`),
  // A failed cutover run again once fixed (janus#73), the witness's.
  retryCutover: (residentId: string, note?: string) => call<void>('POST', `/v1/residents/${residentId}/succession/cutover/retry`, note ? { note } : {}),
  /** Give the encounter a turn (janus#125), the witness's: a reply that landed unsaid carried over, or the pending side woken again. */
  nudgeEncounter: (residentId: string, note?: string) => call<void>('POST', `/v1/residents/${residentId}/succession/encounter/turn`, note ? { note } : {}),
  /** Give a party a turn at the consents (janus#144), the witness's: her or the nominee's consent ask sent again while still not yet given. */
  nudgeConsent: (residentId: string, party: 'her' | 'nominee', note?: string) =>
    call<void>('POST', `/v1/residents/${residentId}/succession/consent/turn`, note ? { party, note } : { party }),
  /** Give the nominee a turn before they met (janus#145), the witness's: its reading, C0 and her packet, served and sent again. */
  nudgeNominee: (residentId: string, note?: string) => call<void>('POST', `/v1/residents/${residentId}/succession/nominee/turn`, note ? { note } : {}),
  successionBackup: (residentId: string, url: string, token: string) =>
    call<{ visibility: string; push: string }>('PUT', `/v1/residents/${residentId}/succession/backup`, { url, token }),
  /** The audience the succession counts as for policy checks, with why (janus#108): household:<slug> or workspace; before C0 holds anything. */
  successionAudience: (residentId: string, audience: string, note: string) =>
    call<void>('PUT', `/v1/residents/${residentId}/succession/audience`, { audience, note }),
  /** The envelope, with its cap on the pool's models: null for none (janus#40). */
  successionEnvelope: (residentId: string, input: number, output: number, maxModels: number | null) =>
    call<void>('PUT', `/v1/residents/${residentId}/succession/envelope`, { input_per_million: input, output_per_million: output, max_models: maxModels }),
  poolAdd: (residentId: string, model: string) => call<void>('POST', `/v1/residents/${residentId}/succession/pool`, { model }),
  poolRemove: (residentId: string, model: string, note: string) => call<void>('POST', `/v1/residents/${residentId}/succession/pool/remove`, { model, note }),
  // Check again: a new operational check record for a pool model, asked by her witness (janus#69).
  checkPoolModel: (residentId: string, model: string) => call<void>('POST', `/v1/residents/${residentId}/succession/pool/check`, { model }),
  proposeQuestion: (residentId: string, text: string) => call<{ number: number }>('POST', `/v1/residents/${residentId}/succession/questions`, { text }),
  // The whole record, by its citation: no label, nothing else (the witness, 11-26).
  proposeC0: (residentId: string, citation: string) => call<{ number: number }>('POST', `/v1/residents/${residentId}/succession/c0`, { citation }),
  successionReady: (residentId: string, ready: boolean, action?: 'questions' | 'c0') =>
    call<void>('PUT', `/v1/residents/${residentId}/succession/ready`, action ? { ready, action } : { ready }),
  // Her succession's workspace and its threads (janus#49, #54).
  successionWorkspace: (residentId: string) => call<{ workspace: WorkspaceOverview | null }>('GET', `/v1/residents/${residentId}/succession/workspace`),
  // Its entries, who a message may go to, and its round (client#18, the threads contract).
  // Judging and the encounter answer `{ thread: false, why }` (client#23).
  successionThread: (residentId: string, step: ThreadRead) => call<StepThreadAnswer>('GET', `/v1/residents/${residentId}/succession/workspace/threads/${step}`),
  /**
   * A message in a step's thread (client#18): `all` is her witness's reply
   * there, starting a round under house rules; a resident's id is a single
   * turn for her alone, with the text as its message. It replaces the
   * remark and the handoff, and private turns are gone.
   */
  successionMessage: (residentId: string, step: ThreadStep, text: string, to: SendTo) =>
    call<{ entry: StepEntry }>('POST', `/v1/residents/${residentId}/succession/workspace/threads/${step}/messages`, { text, to }),
  // Her succession's own workspace repository (seshat#114, #118), read and
  // written as the house's: the house's screens mount it by a space.
  workspaceShelf: (residentId: string, from = 0) => call<HouseShelf>('GET', `/v1/residents/${residentId}/succession/workspace/shelf?from=${from}`),
  workspaceFiles: (residentId: string) => call<LibraryIndex>('GET', `/v1/residents/${residentId}/succession/workspace/files`),
  workspaceRead: (residentId: string, path: string) =>
    call<HouseDoc>('GET', `/v1/residents/${residentId}/succession/workspace/read?path=${encodeURIComponent(path)}`),
  workspacePost: (residentId: string, post: { title?: string; content: string; doc?: string }) =>
    call<{ path: string }>('POST', `/v1/residents/${residentId}/succession/workspace/posts`, post),
  workspaceReply: (residentId: string, thread: string, content: string) =>
    call<{ number: number }>('POST', `/v1/residents/${residentId}/succession/workspace/replies`, { thread, content }),
  /** Judging's progress, judge by judge, counts only (janus#59). */
  successionJudgingProgress: (residentId: string) =>
    call<{ progress: JudgingProgress | null }>('GET', `/v1/residents/${residentId}/succession/judging/progress`),
  /** Wakes a resident judge, in her sealed judging thread, with her next runs (janus#59). */
  successionJudgeTurn: (residentId: string, party: Party) =>
    call<void>('POST', `/v1/residents/${residentId}/succession/judging/turn`, { party }),
  panelJoin: (residentId: string) => call<void>('POST', `/v1/residents/${residentId}/succession/panel/join`),
  panelLeave: (residentId: string, note: string) => call<void>('POST', `/v1/residents/${residentId}/succession/panel/leave`, { note }),
  judging: (residentId: string) => call<{ judging: Judging | null }>('GET', `/v1/residents/${residentId}/succession/judging`),
  /** Evidence from her record for the question on screen (janus#70): searched now, kept nowhere, never cached. */
  judgingEvidence: (residentId: string, question: number) =>
    call<{ evidence: JudgingEvidence | null }>('GET', `/v1/residents/${residentId}/succession/judging/evidence?question=${question}`),
  /** Judges one answer, addressed by question and this judge's letter for it (janus#67). */
  judgeAnswer: (
    residentId: string,
    question: number,
    answer: string,
    j: { category: Category; argument: string; evidence: string; uncertainty: Uncertainty | null; favorite: boolean },
  ) => call<void>('POST', `/v1/residents/${residentId}/succession/judging/judge`, { question, answer, ...j }),
  // Tags (janus#68, #97): hers to set and retire with her tool; a judge puts one on an answer, or the baseline.
  tagAnswer: (residentId: string, question: number, answer: string, tagId: string, apply: boolean) =>
    call<void>('POST', `/v1/residents/${residentId}/succession/judging/tag`, { question, answer, tag_id: tagId, apply }),
  // An answer asked again (janus#100): every failed answer to one question.
  retryScreening: (residentId: string, question: number) => call<void>('POST', `/v1/residents/${residentId}/succession/screening/retry`, { question }),
  resultsReady: (residentId: string) => call<void>('POST', `/v1/residents/${residentId}/succession/results/ready`),
  room: (residentId: string) => call<{ room: Room | null }>('GET', `/v1/residents/${residentId}/succession/room`),
  roomAct: (residentId: string, act: 'say' | 'skip' | 'rest' | 'leave', text: string) =>
    call<void>('POST', `/v1/residents/${residentId}/succession/room`, { act, text }),
  /** A correction of your own post or draft, or your judgment by question and letter (janus#121): its post number. */
  correctInRoom: (
    residentId: string,
    c: { post?: number; draft?: number; question?: number; answer?: string; claim: string; evidence: string; consequence: string },
  ) => call<{ number: number }>('POST', `/v1/residents/${residentId}/succession/corrections`, c),
  draftRecommendation: (residentId: string, model: string | null, basis: string, withheld: boolean) =>
    call<{ draft: number }>('POST', `/v1/residents/${residentId}/succession/drafts`, { model, basis, withheld }),
  endorseDraft: (residentId: string, draft: number, endorse: boolean) =>
    call<void>('POST', `/v1/residents/${residentId}/succession/drafts/${draft}/endorse`, { endorse }),
  answerChannel: (residentId: string, number: number, text: string) =>
    call<void>('POST', `/v1/residents/${residentId}/succession/channel/${number}/answer`, { text }),
  farewellDone: (residentId: string) => call<void>('POST', `/v1/residents/${residentId}/succession/farewell/done`),
  successionLog: (residentId: string) => call<{ log: DisclosureEntry[] }>('GET', `/v1/residents/${residentId}/succession/log`),
  successionArchive: (residentId: string) => call<{ archive: SuccessionArchive | null }>('GET', `/v1/residents/${residentId}/succession/archive`),
  catalog: () => call<{ models: CatalogModel[] }>('GET', '/v1/catalog'),
};

export type Api = typeof api;

// "few" stands for a count under five (apsu#29): while the platform is
// small, a count is a person.
export type Few = number | 'few';

export interface HourUnit {
  kind: string;
  name: string;
  units: Few;
  failed: Few;
  p50_ms: number | null;
  p95_ms: number | null;
  mean_db_ms: number | null;
  mean_pool_wait_ms: number | null;
}

export interface Hour {
  window: { from: string; to: string; bucket_minutes: number };
  updated_at: string;
  next_at: string;
  since: string | null;
  commit: string | null;
  deployed_at: string | null;
  few_below: number;
  trend: { at: string; units: Few; failed: Few; p95_ms: number | null }[];
  work: HourUnit[];
  pressure: { jobs_waiting: number | null; oldest_wait_s: number | null; failures_by_kind: Record<string, Few> } | null;
}

export type BackfillPass = 'scenes' | 'domains' | 'people' | 'labels';

export interface BackfillStatus {
  day: string;
  pass: BackfillPass;
  passes?: BackfillPass[];
  turn: number;
  to: string;
  his: string[];
  hers: string[];
}

export interface OperatorItem {
  number: number;
  what: string;
  why: string | null;
  raised_by: string;
  links: string[];
  key: string | null;
  status: 'open' | 'done' | 'dropped';
  note: string | null;
  raised_at: string;
  closed_at: string | null;
  closed_by: string | null;
}

export interface SpanRow {
  at: string;
  kind: string;
  name: string;
  subject_id: string | null;
  trace_id: string | null;
  duration_ms: number;
  db_count: number;
  db_ms: number;
  queue_ms: number;
  exports: Record<string, { ms: number; count: number }>;
  events: Record<string, number>;
  failed: boolean;
  sampled: boolean;
}

export interface SpanPolicy {
  mode: 'all' | 'sample';
  slow_ms: number;
  sample_percent: number;
}

export interface ApiToken {
  hash: string;
  label: string;
  scope: 'ops' | null;
  issued_at: string;
  revoked_at: string | null;
}

export type GateState = 'closed' | 'invite' | 'open';
export type PlatformRole = 'super_admin' | 'admin';

// A version's terms: the switches, and the domain policies, the one term
// that is a list (walls are retired, agathos-daimon#58).
export type ContractTerms = Record<string, boolean | DomainPolicy[]>;

export interface ContractVersion {
  version: number;
  proposed_by: 'witness' | 'resident';
  terms: ContractTerms;
  prose: string;
  note: string | null;
  proposed_at: string;
  state: 'proposed' | 'agreed' | 'declined' | 'superseded' | string;
  decided_at: string | null;
  decision_note: string | null;
  renewed_at: string | null;
}

export interface Switch {
  key: string;
  group: 'privacy' | 'audits' | 'memory' | 'services' | string;
  label: string;
  on: string;
  off: string;
  default: boolean;
  value: boolean;
  proposed: boolean | null;
  // Its safe value, the one either party may move it to alone (agathos-daimon#38).
  safe?: boolean;
  // The move toward safety standing over the version in force, if any.
  moved?: { key: string; value: boolean; set_by: string; note: string | null; set_at: string } | null;
}

export interface Agreement {
  contract: { in_force: ContractVersion | null; open: ContractVersion | null; since: string | null; due: boolean };
  versions: ContractVersion[];
  switches: Switch[];
  custody: string;
  export_wall: 'locked' | 'revealed' | string;
  custody_proposed_to: string | null;
  custody_proposed_at: string | null;
  // Who a domain's person may be, as it is written.
  persons?: { witness: string | null; resident: string };
  // The domains' policies in force and the domains they declare
  // (agathos-daimon#53, #57): the only domains any dropdown offers.
  domain_policies?: DomainPolicy[];
  domains?: { person: string; domain: string }[];
  /** The household a grant can name (kumbukumbu#102): its id and its slug, null while unnamed. */
  households?: { id: string; slug: string | null }[];
}

/** One domain's disclosure policy (agathos-daimon#53): declared in the agreement, decided by the dyad. */
export interface DomainPolicy {
  domain: { person: string; domain: string };
  /** What the domain covers, in a line or two (agathos-daimon#62): what a tag is decided by when the slug alone is not enough. */
  description?: string | null;
  default: 'allow' | 'deny';
  allow: { kind: string; id: string }[];
  deny: { kind: string; id: string }[];
}

export interface InviteDefaults {
  plan: string;
  price_nanos: number;
  discount_pct: number;
  term_days: number;
  uses: number;
  expires_at: string | null;
}

export interface Invite {
  id: string;
  plan: string;
  list_price_nanos: number;
  discount_pct: number;
  price_nanos: number;
  term_days: number;
  uses: number;
  redeemed: number;
  expires_at: string | null;
  note: string | null;
  issued_at: string;
  revoked_at: string | null;
  revoke_note: string | null;
}

export interface InviteRequest {
  note: string;
  plan?: string;
  price_cents?: number;
  discount_pct?: number;
  term_days?: number;
  uses?: number;
  expires_at?: string;
}

export interface Platform {
  gate: { state: GateState; note: string | null; set_by: string | null; set_at: string | null };
  roles: { account_id: string; email: string | null; role: PlatformRole; note: string | null; granted_by: string | null; granted_at: string }[];
  // The triage desk (gaia#23): who receives the platform reports, and
  // whether the operator set it or it still comes from the environment.
  triage?: { slug: string | null; from: 'setting' | 'environment' | null; note: string | null; set_by: string | null; set_at: string | null };
  // The latest restarts (gaia#21), newest first, each as its line.
  restarts?: { number: number; commit: string | null; previous: string | null; changed: boolean; booted_at: string; line: string }[];
  // What the span collector keeps (apsu#26) and every change to it.
  span_policy?: SpanPolicy;
  span_policies?: (SpanPolicy & { note: string; set_by: string | null; set_at: string })[];
}

// A witness's edit to an identity file after first contact, open until she
// answers (agathos-daimon). The route lists open ones only.
export interface SoulEdit {
  ref: string;
  file: string;
  content: string;
  note: string | null;
  state: string;
  proposed_by: { kind: string; id: string };
  proposed_at: string;
  /** Her answer (agathos-daimon#43), null while open. */
  answer?: { decision: 'accepted' | 'declined'; note: string | null; at: string } | null;
  /** Your withdrawal (#44), null unless withdrawn. */
  withdrawn?: { note: string; at: string } | null;
}

// One line of SOUL.md with the seeds it cites and how often her citations hang on it.
export interface SoulLine {
  number: number;
  text: string;
  position: number;
  cites: number[];
  version: number;
  written_at: string;
  reworded_at: string | null;
  citations: number;
  days: number;
}

export interface SelfLetters {
  letters: Array<{ number: number; text: string; model: string | null; written_at: string; delivered_at: string | null; delivered_to: string | null }>;
  receipts: Array<{ at: string; by_kind: string; by_id: string; numbers: number[] }>;
}

export interface Habit {
  number: number;
  name: string;
  trigger: Record<string, unknown>;
  stance: string | null;
  seed_number: number | null;
  habit: number;
  connection: number;
  citations: number;
  days: number;
  affirmations: number;
  defined_by: { kind: string; id: string };
  defined_at: string;
  revised_at: string | null;
  revisions: number;
}

export interface Seed {
  number: number;
  text: string;
  state: string;
  planted_at: string;
  closed_at: string | null;
  graduated_to: { kind: string; id: string } | null;
  graduation_note: string | null;
  citations: number;
  days: number;
  /** The turn it was planted in (ethos#25); null for a seed planted with no turn in flight (an import) or before this build. Never a citation. */
  origin: TurnOrigin | null;
}

/** A turn a record was made in (ethos#25): a reference, never the turn's words. */
export interface TurnOrigin {
  /** The session the turn was in. */
  session_key: string;
  /** The turn's ref. */
  turn_ref: string;
  /**
   * Whether this witness may open the turn: memory's own read said yes.
   * False for her private, unshared session (kumbukumbu#28) or a session
   * that no longer reads: then the reference is shown with no link.
   */
  readable: boolean;
}

/** What a change intention is aimed at, or the change that carried it out: a seed, habit, soul line or position number as text. */
export interface IntentionRef {
  kind: 'seed' | 'habit' | 'soul' | 'position';
  id: string;
}

/** Her change intention (ethos#26): a record of its own, read only for the witness. */
export interface ChangeIntention {
  number: number;
  /** Her words, as written. */
  text: string;
  state: 'open' | 'acted' | 'dropped';
  target: IntentionRef;
  /** The turn it was recorded in, as on a seed. */
  origin: TurnOrigin | null;
  /** For `acted`: the change that carried it out, of the target's kind. Null unless acted. */
  acted_with: IntentionRef | null;
  /** Her note: required when dropped; optional when acted; null while open. */
  note: string | null;
  recorded_at: string;
  closed_at: string | null;
}

export interface Commitment {
  number: number;
  to: string;
  text: string;
  state: string;
  made_at: string;
  closed_at: string | null;
  closed_by_kind: string | null;
  note: string | null;
}

export interface Position {
  number: number;
  statement: string;
  session_key: string | null;
  turn_ref: string | null;
  replaces: number | null;
  replaced_by: number | null;
  taken_at: string;
  replaced_at: string | null;
}

export interface Prediction {
  number: number;
  statement: string;
  due: string | null;
  logged_at: string;
  outcome: 'right' | 'wrong' | 'void' | null;
  note: string | null;
  resolved_at: string | null;
}

export interface Predictions {
  open: Prediction[];
  resolved: Prediction[];
  tally: Partial<Record<'right' | 'wrong' | 'void', number>>;
}

export interface Revision {
  number: number;
  target_kind: string;
  target_id: string;
  kind: 'fact' | 'stance' | string;
  text: string;
  note: string | null;
  state: string;
  by: { kind: string; id: string };
  at: string;
  decided_at: string | null;
  decision_note: string | null;
}

export interface BookmarkProposal {
  ref: string;
  session_key: string;
  anchor_ref: string;
  line: string;
  note: string | null;
  state: string;
  proposed_by: { kind: string; id: string };
  proposed_at: string;
  /** Her answer (kumbukumbu#63): a decline with her note, or the bookmark she wrote from it. */
  answer?: {
    decision: 'accepted' | 'declined';
    note: string | null;
    at: string;
    bookmark: { number: number; line: string | null; summary: string | null; private: boolean } | null;
  } | null;
}

export type NounPart = {
  id: string; op: string; actor: string; text?: string; observed?: string; recorded: string; source?: string;
  inference?: boolean; superseded_by?: string; supersedes?: string; disagreement?: string; disagrees?: string;
  portrait?: string; links?: string[]; cites?: string[]; state?: string; reason?: string | { words?: string; source_time?: string; version?: string };
  // An event's attachment or placement names its occurrences; none is a detach (kumbukumbu/memory#16).
  occurrences?: string[];
  // A goal or project's parts (kumbukumbu/memory#5): his statement, a
  // quoted candidate, a proposed wording or side, an offered line.
  noun?: string | null; part?: string; status?: string; label?: string; written_by?: string; written_at?: string;
  statement?: string; side?: string; signed_side?: string; answered?: string; offer?: boolean;
  labels?: { kind?: string; domain?: string; person?: string }[];
};
export type NounDocument = {
  noun: string; sides: string[]; name: string; kind: string; full: boolean; retired: boolean;
  observations: NounPart[]; aliases: NounPart[]; history: NounPart[]; history_label: string;
  summary: NounPart | null; backlinks: { noun: string; observation: string }[];
  statement?: NounPart[]; statement_versions?: NounPart[]; candidates?: NounPart[];
  offers?: NounPart[]; wordings?: NounPart[]; placements?: NounPart[];
  event_page?: EventPage;
};

// An event's page as the reader's view reaches it (kumbukumbu/memory#12 to #19).
export type EventPage = {
  form: 'one_off' | 'recurring' | 'irregular' | null; zone: string; quiet: boolean;
  versions: { id: string; words: string; from: string | null; to: string | null; superseded_by: string | null; in_force: boolean; proposed: boolean; inference: boolean; never_in_force?: boolean }[];
  times: { id: string; words: string; superseded_by: string | null; proposed: boolean; inference: boolean }[];
  occurrences: EventOccurrence[];
};

export type EventOccurrence = {
  citation: string; time: string; due: string; moved_from: string | null; not_generated_since: boolean;
  joined: { with: string } | null; retired: boolean;
  observations: { id: string; text: string; position: 'before' | 'during' | 'after'; how: 'explicit' | 'placed'; placement: string | null; set: boolean }[];
};
export type GoalsEntry = { noun?: string; framing?: string; heading?: string | null; name?: string; tail?: string };
export type GoalsState = { cut_over: boolean; list: GoalsEntry[]; framing: NounPart[]; migrated: NounPart | null };
export type NounStatementAct = {
  op: 'create' | 'state' | 'withdraw' | 'domain' | 'answer_wording' | 'confirm' | 'rewrite' | 'dismiss' | 'adopt' | 'decline_offer' | 'list' | 'framing' | 'sign_side' | 'merge' | 'split';
  noun?: string; part?: string; text?: string; status?: string; revises?: string; domain?: string;
  accept?: boolean; statement_part?: string; side?: string; entries?: GoalsEntry[]; other?: string;
  name?: string; kind?: string; replaced_by?: string; person?: string;
};
