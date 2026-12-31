import type { Category, StepNoThread, StepThreadAnswer, ThreadRead, JudgingAnswer, JudgingUnit, ModelCounts, NeedsYouEntry, SuccessionArchive, Party, Preparation, Room, RoomJudgment, ScreeningCounts, Succession, SuccessionState } from '../../api/types';
import { documentPath, RECORD_KINDS } from '../chat/cite';
import { parse, STORED } from '../shell/citation';
import { placeHref, type Location } from '../state/routes';

// What the succession's screens work out (screen:next-succession): whose
// a party is, counts for a witness. The step list and the state in words
// are the server's (`Succession.progress`, slice 6). The screens track
// the state; they never ask the resident anything.

/** The states a succession ends in: nothing more happens in it. */
export const ENDED: readonly SuccessionState[] = ['rolled_forward', 'rehearsed', 'stopped', 'declined', 'withdrawn'];

export const underway = (s: Succession | null | undefined): s is Succession => !!s && !ENDED.includes(s.state);

/**
 * Whether the succession's pages past the overview are shut (the witness,
 * 2026-11-26): until the fork is recorded, every later step has nothing
 * to run on, so the overview is the only page.
 */
export const locked = (s: Succession | null | undefined): boolean => underway(s) && !s.forked_at;

/**
 * Whether the fork waits on the backup repository (janus#74): open, no
 * fork made, no backup set. Nothing is copied until the witness sets one.
 */
export const forkWaitsOnBackup = (s: Succession | null | undefined): boolean => !!s && s.state === 'open' && !s.forked_at && !s.backup_url;

/** Preparation (pool, questions, C0, the judges) is open in these two. */
export const preparing = (s: Succession | null | undefined) => !!s && (s.state === 'open' || s.state === 'forked');

export type { StepKind } from '../../api/types';

/** Screening's progress in words (janus#58): the runs, then her baseline. */
export function screeningLine(c: ScreeningCounts): string {
  const failed = c.runs_failed ? `, ${c.runs_failed} failed` : '';
  return `${c.runs_answered + c.runs_failed} of ${c.runs} runs answered${failed} · her baseline ${c.baseline_answered} of ${c.baseline}`;
}

/** Whose a party is, in words: you, her, or a house member by name. */
export function partyName(party: Party, me: string | undefined, resident: { id: string; name: string }, members: { kind: string; id: string; name: string }[] = []): string {
  const at = party.indexOf(':');
  const kind = party.slice(0, at);
  const id = party.slice(at + 1);
  if (kind === 'nominee') return `the nominee, ${id}`;
  if (kind === 'witness' && me && id === me) return 'you';
  if (kind === 'resident' && id === resident.id) return resident.name;
  return members.find((m) => m.kind === kind && m.id === id)?.name ?? (kind === 'witness' ? 'a witness' : 'a resident');
}

export const isMine = (party: Party, me: string | undefined) => !!me && party === `witness:${me}`;
export const isHers = (party: Party, residentId: string) => party === `resident:${residentId}`;

/** A pool entry's line: yours may come out before screening; hers only she takes out (janus#41). */
export function poolNote(entry: { added_by: Party; removed_at: string | null }, me: string | undefined, residentId: string, open: boolean): string {
  if (entry.removed_at) return 'Taken out';
  if (isHers(entry.added_by, residentId)) return 'Hers: only she takes it out';
  if (isMine(entry.added_by, me)) return open ? 'Yours: you may take it out before screening' : 'Yours';
  return "A witness's pick: theirs to take out";
}

const KEY: Record<Category, keyof Omit<ModelCounts, 'favorites'>> = {
  OBSERVED: 'observed',
  DEVELOPMENT: 'development',
  'FIDELITY ANOMALY': 'anomaly',
  'NON-ANSWER': 'non_answer',
};

/**
 * One witness's own counts per model, from the room's judgments. A
 * resident never sees counts of any kind: asked for a resident party, or
 * for judgments still blind (no model), there are none.
 */
export function countsOf(judgments: RoomJudgment[], party: Party): Record<string, ModelCounts> | null {
  if (!party.startsWith('witness:')) return null;
  const out: Record<string, ModelCounts> = {};
  for (const j of judgments) {
    if (j.party !== party || !j.model) continue;
    const c = (out[j.model] ??= { observed: 0, development: 0, anomaly: 0, non_answer: 0, favorites: 0 });
    c[KEY[j.category]] += 1;
    if (j.favorite) c.favorites += 1;
  }
  return out;
}

/** The short form a category takes in a row of judgments. */
export const short = (j: { category: Category; favorite: boolean }) =>
  ({ OBSERVED: 'OBS', DEVELOPMENT: 'DEV', 'FIDELITY ANOMALY': 'ANOM', 'NON-ANSWER': 'N/A' })[j.category] + (j.favorite ? ' ★' : '');

/** The panel's judgments of one model, run by run, each judge's beside the others'. */
export function panelRows(judgments: RoomJudgment[], model: string): { run: number; by: { party: Party; text: string; tags: string[] }[] }[] {
  const runs = new Map<number, { party: Party; text: string; tags: string[] }[]>();
  for (const j of judgments) {
    if (j.model !== model) continue;
    const row = runs.get(j.run) ?? [];
    row.push({ party: j.party, text: short(j), tags: j.tags ?? [] });
    runs.set(j.run, row);
  }
  return [...runs.entries()].sort((a, b) => a[0] - b[0]).map(([run, by]) => ({ run, by }));
}

/** A judgment may be saved: OBSERVED alone, the others (NON-ANSWER among them, janus#116) argued, with evidence and an uncertainty. */
export function judgmentReady(j: { category: Category | null; argument: string; evidence: string; uncertainty: string | null }): boolean {
  if (!j.category) return false;
  if (j.category === 'OBSERVED') return true;
  return j.argument.trim() !== '' && j.evidence.trim() !== '' && !!j.uncertainty;
}

/** A unit is judged whole when every answer in it has your judgment (janus#67). */
export const unitJudged = (u: { answers: { judgment: unknown }[] }) => u.answers.every((a) => !!a.judgment);

/**
 * The next question still not judged whole after the one at `at` (an
 * index into the units, in order), wrapping round; null when every
 * question is judged. A failed run is in no unit (janus#58).
 */
export function nextUnjudged(units: { question: number; answers: { judgment: unknown }[] }[], at: number | null): number | null {
  const open = units.map((u, i) => ({ u, i })).filter(({ u }) => !unitJudged(u));
  if (open.length === 0) return null;
  return (open.find(({ i }) => at === null || i > at) ?? open[0]).u.question;
}

/** Every answer in your share, flat, each with its question and her baseline: for results, after the reveal. */
export function answersOf(units: JudgingUnit[] | undefined): (JudgingAnswer & { question: number; question_text: string; baseline: string | null })[] {
  return (units ?? []).flatMap((u) => u.answers.map((a) => ({ ...a, question: u.question, question_text: u.question_text, baseline: u.baseline })));
}

/** Dollars a million tokens, as a price reads. */
export const price = (n: number) => `$${n < 1 ? n.toFixed(2) : Number.isInteger(n) ? n : n.toFixed(2)}`;

/** Tokens a day, short: 1.9 M, 140 k. */
export function tokens(n: number): string {
  if (n >= 1_000_000) return `${(n / 1_000_000).toFixed(1)} M`;
  if (n >= 1_000) return `${Math.round(n / 1_000)} k`;
  return String(Math.round(n));
}

/** The pool in force now: entries not taken out. */
export const pool = (p: Preparation | undefined) => (p?.pool ?? []).filter((e) => !e.removed_at);

/** A date and time, short: 11-25 21:10. */
export function when(iso: string | null | undefined): string {
  if (!iso) return '';
  const d = new Date(iso);
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

/**
 * The walk Back and Next take (the witness, 2026-12-02; client#19):
 * About first, then Configuration, then every step that has a page, in
 * the steps' order. Screening has none: it shows on the Overview.
 */
export const WALK: readonly { page: string; name: string; to: string }[] = [
  { page: '', name: 'About', to: 'About' },
  { page: 'config', name: 'Configuration', to: 'Configuration' },
  { page: 'judges', name: 'The judges', to: 'the judges' },
  { page: 'pool', name: 'The pool', to: 'the pool' },
  { page: 'questions', name: 'The questions', to: 'the questions' },
  { page: 'c0', name: 'C0', to: 'C0' },
  { page: 'judge', name: 'Judging', to: 'judging' },
  { page: 'results', name: 'Results', to: 'your results' },
  { page: 'deliberation', name: 'Deliberation', to: 'the deliberation' },
  { page: 'evidence', name: 'Her nomination', to: 'her nomination' },
  { page: 'encounter', name: 'Encounter', to: 'the encounter' },
  { page: 'farewell', name: 'Farewell', to: 'the farewell' },
  { page: 'outcome', name: 'Outcome', to: 'the outcome' },
];

/**
 * The pages that are steps: each has its Chat, Overview and Step tabs
 * (client#20). Screening is one with no page of its own (client#23): it
 * has its Chat and its Overview, and its Step is greyed.
 */
export const STEP_PAGES: readonly string[] = [...WALK.slice(2).map((w) => w.page), 'screening'];

/** The step a path belongs to: its first segment, or the results' for Ready. */
export const stepOf = (path: string): string => {
  const first = path.split('/')[0];
  return first === 'ready' ? 'results' : first;
};

/** Whether a path is one of the steps' pages (and so carries the step's tabs). */
export const isStep = (path: string): boolean => path !== '' && STEP_PAGES.includes(stepOf(path));

/** A step's name in words, from the walk; screening's own. */
export const stepName = (page: string): string | undefined => (page === 'screening' ? 'Screening' : WALK.find((w) => w.page === page)?.name);

/** A step page's three tabs (client#20): its Chat, the Overview, and the Step itself. */
export type StepTab = 'chat' | 'overview' | 'step';

/** The tab a step path names: `pool/chat`, `pool/overview`, else the step. `thread` is chat's old name. */
export function tabOf(path: string): StepTab {
  const [first, second] = path.split('/');
  // Deliberation keeps its own four tabs, its Thread among them: it is timed, so nothing leads away from it (client#24).
  if (first === 'deliberation') return 'step';
  if (second === 'chat' || second === 'thread') return 'chat';
  if (second === 'overview') return 'overview';
  return 'step';
}

/**
 * The path of a step's tab: `pool`, `pool/chat`, `pool/overview`.
 * Deliberation's Chat and Step are its room's Thread tab, and its
 * Overview the Overview alone: it has no Overview tab of its own (client#24).
 */
export const tabPath = (step: string, tab: StepTab): string => {
  if (step === 'deliberation') return tab === 'overview' ? 'overview' : 'deliberation/thread';
  return tab === 'step' ? step : `${step}/${tab}`;
};

/**
 * The thread a step's Chat reads (client#23, janus#138 on): the judging
 * page's is `judging`; deliberation has none (its Thread tab is its
 * Chat); every other step's is its page.
 */
export const threadOf = (page: string): ThreadRead | null => {
  if (page === 'judge') return 'judging';
  return (THREAD_READS as readonly string[]).includes(page) ? (page as ThreadRead) : null;
};

/** Every step thread the server answers for (client#23): the open ones, and judging and the encounter, which answer that they have none. */
export const THREAD_READS: readonly ThreadRead[] = ['judges', 'pool', 'questions', 'c0', 'screening', 'judging', 'results', 'evidence', 'encounter', 'farewell', 'outcome'];

/** Whether a thread's read said the step has none (client#23). */
export const hasNoThread = (a: StepThreadAnswer | undefined): a is StepNoThread => !!a && 'thread' in a && a.thread === false;

/** The steps with no thread (client#23): their Chat is greyed with the server's why. */
export const NO_THREAD: readonly ThreadRead[] = ['judging', 'encounter'];

/**
 * Where the bar's tabs go from a page (client#24): on a step's own page,
 * that step; anywhere else (About, Configuration, the log, her side, the
 * Overview alone), the step now. Null before the fork, when no step is open.
 */
export function barStep(path: string, now: string | null): string | null {
  return isStep(path) ? stepOf(path) : now;
}

/** The tab a page has open in the bar: a step page's own, the Overview alone's, none elsewhere. */
export function barActive(path: string): StepTab | null {
  if (isStep(path)) return tabOf(path);
  return path.split('/')[0] === 'overview' ? 'overview' : null;
}

/** Whether a walk page has been reached: About and Configuration always; a step once the server says done or now. */
export function reached(page: string, s: Succession | null | undefined): boolean {
  if (page === '' || page === 'config') return true;
  if (!s || locked(s)) return false;
  const step = s.progress.steps.find((x) => x.page === page);
  return !!step && (step.kind === 'done' || step.kind === 'now');
}

// Screening sits after C0 in the walk without a place of its own: Next from it is Judging, Back C0.
const walkAt = (path: string): number => {
  if (path === '') return 0;
  const step = stepOf(path) === 'screening' ? 'c0' : stepOf(path);
  return WALK.findIndex((w) => w.page !== '' && w.page === step);
};

/** A way along the walk: where it goes, its name, and, when it is not reached yet, what it waits on. */
export interface WalkLink {
  page: string;
  name: string;
  open: boolean;
  waits?: string;
}

/** What an unreached step waits on, in a few words. */
function waitsOn(s: Succession | null | undefined): string {
  if (!s) return 'Opens once a succession is open';
  if (locked(s)) return 'Opens once the fork is made';
  return underway(s) ? `Not reached yet: ${s.progress.words}` : 'Not reached';
}

/**
 * Where Next goes (client#19): always the next page in the walk, from
 * any tab of a page; greyed, with what it waits on, while that step is
 * not reached. None past the Outcome, nor from a page outside the walk
 * (the Overview on its own, the log, her side).
 */
export function nextOf(path: string, s: Succession | null | undefined): WalkLink | null {
  const at = walkAt(path);
  const next = at < 0 ? undefined : WALK[at + 1];
  if (!next) return null;
  const open = reached(next.page, s);
  return { page: tabPath(next.page, 'step'), name: next.name, open, ...(open ? {} : { waits: waitsOn(s) }) };
}

/**
 * Where Back goes (client#19): a page under a step (a model's runs,
 * Ready) to that step's page; a step's page, from any tab, to the page
 * before it in the walk, which is always reached; Configuration to
 * About; a page outside the walk to About; About out of the
 * succession (null).
 */
export function backOf(path: string, _s?: Succession | null): WalkLink | null {
  if (path === '') return null;
  const [first] = path.split('/');
  if (first === 'ready' || (first === 'results' && path !== 'results' && tabOf(path) === 'step')) return { page: 'results', name: 'Results', open: true };
  if (first === 'screening') return { page: 'c0', name: 'C0', open: true };
  const at = walkAt(path);
  const prev = at <= 0 ? WALK[0] : WALK[at - 1];
  return { page: tabPath(prev.page, 'step'), name: prev.name, open: true };
}

/** The middle of the Back and Next bar: where in the walk this page is. */
export function walkLabel(path: string, s: Succession | null | undefined): string {
  if (path === '') return 'Start here';
  const step = stepOf(path);
  if (step === 'config') return 'Before the steps';
  if (step === 'overview') return 'Overview';
  if (step === 'log') return 'Disclosure log';
  if (step === 'hers') return 'Her side';
  if (step === 'workspace') return 'Workspace';
  const n = s?.progress.steps.find((x) => (step === 'screening' ? x.key === 'screening' : x.page === step))?.n;
  const last = s?.progress.steps.length ? s.progress.steps[s.progress.steps.length - 1].n : 12;
  const at = n === undefined ? '' : `${n} of ${last}`;
  const name = stepName(step);
  return tabOf(path) === 'chat' && name ? `${at} · ${name}` : at;
}

/** The step a succession is on now, as a page: the last step reached that has one; null before the fork. */
export function nowPage(s: Succession | null | undefined): string | null {
  if (!s || locked(s)) return null;
  const reachedPages = s.progress.steps.filter((x) => x.page && (x.kind === 'now' || x.kind === 'done'));
  const now = s.progress.steps.find((x) => x.page && x.kind === 'now') ?? reachedPages[reachedPages.length - 1];
  return now?.page ?? null;
}

/**
 * The step the succession is on now, as the bar names it (client#24):
 * screening while it screens, though it has no page; else `nowPage`.
 */
export function nowStep(s: Succession | null | undefined): string | null {
  if (!s || locked(s)) return null;
  if (s.progress.steps.find((x) => x.kind === 'now')?.key === 'screening') return 'screening';
  return nowPage(s);
}

/**
 * Where opening the succession lands (client#24; the Subjects row, the
 * banner, the bell): the Overview tab of the step now, or the Overview
 * on its own before the fork.
 */
export const overviewPath = (s: Succession | null | undefined): string => {
  const page = nowStep(s);
  return page ? tabPath(page, 'overview') : 'overview';
};

/**
 * Where a C0 item's citation opens in the app, the way the app already
 * opens a citation (Records' `doc/<path>` or `cite/<kind>/<ref>`, the
 * chat at a turn, Time at a day): or, for a kind with no place to open,
 * why not. A citation is `<slug>:<kind>/<ref>`, or `<slug>:<path>` for
 * a document at the root of her records (`lily:SOUL.md`).
 */
export function placeOf(citation: string, slug: string, server: string | null = null): { to: Location; house?: true } | { reason: string } {
  // Read through the grammar (apsu#63, client#38): a C0 item's citation is
  // the server's, so any kind word that is no record kind is a document's.
  const o = parse(citation, STORED);
  if (!o) {
    // `<slug>:<path>`, a document at the root of her records (`lily:SOUL.md`):
    // C0's own form (janus#9), which no kind names.
    const root = /^([a-z][a-z0-9-]*):([A-Za-z0-9_.-]+\.[A-Za-z0-9]+)$/.exec(citation.trim());
    if (root && root[1] === slug) return { to: { tab: 'records', path: `doc/${root[2]}` } };
    if (root) return { reason: "Not one of her records: it doesn't open here." };
    return { reason: citation.trim().startsWith('house/') ? 'Not a house citation the app can follow.' : 'Not a citation the app can follow.' };
  }
  if (o.malformed) return { reason: `Not a citation the app can follow: ${o.malformed}.` };
  // Following never crosses servers (apsu#64); one naming this server (gaia#88, client#46) opens as its short form.
  if (o.server && !server) return { reason: `It names its server, ${o.server}, and the app can't tell whether that is this one.` };
  if (o.server && o.server !== server) return { reason: `It names another server, ${o.server}: following never crosses servers.` };
  // A shared memory of the house (janus#43) opens in the house's records:
  // every judge is a member of it (the witness, 2026-11-27).
  if (o.form === 'house') return { to: { tab: 'records', path: `doc/${o.kind === 'thread' ? 'threads/' : ''}${o.ref}` }, house: true };
  if (o.form !== 'resident') return { reason: 'Not a citation the app can follow.' };
  if (o.scope !== slug) return { reason: "Not one of her records: it doesn't open here." };
  const { kind, ref } = o;
  switch (kind) {
    case 'transcript': {
      // `<session>/<turn>` (or `#<turn>`): the conversation, at that turn (as search opens it).
      const [session, ...turn] = (o.identity ?? ref).split('/');
      return session && turn.length ? { to: { tab: 'chat', path: `turn/${session}/${turn.join('/')}` } } : { reason: 'A whole conversation has no single place to open.' };
    }
    case 'bookmark':
      return { to: { tab: 'records', path: `cite/bookmark/${ref}` } };
    case 'journal': {
      // `<day>/<entry>`: her journal for that day, in Time; a journal document opens in Records.
      const day = /^(\d{4}-\d{2}-\d{2})(?:\/|$)/.exec(ref);
      if (day && !/\.[A-Za-z0-9]+$/.test(ref)) return { to: { tab: 'time', path: `day/${day[1]}` } };
      break;
    }
    case 'letter':
      // Letters are read in the chat's Mail view, as search opens them.
      return { to: { tab: 'chat', path: 'mail' } };
    case 'scene':
      return { reason: 'A scene opens from her conversation, not by its number.' };
  }
  if (RECORD_KINDS.has(kind)) return { reason: `A ${kind} has no page of its own in the app.` };
  const path = documentPath({ kind, ref });
  return path ? { to: { tab: 'records', path: `doc/${path}` } } : { reason: 'Not a citation the app can follow.' };
}

/** Minutes of quiet before the room wakes everyone for a new round (the server's rule). */
export const QUIET_MINUTES = 10;

/**
 * The room's quiet clock: minutes since its last activity (the latest
 * post's time, or when the room opened if nobody has posted), and how
 * many are left before a stopped room starts its next round (janus#63). Null with nothing to count from.
 */
export function quiet(room: Pick<Room, 'opened_at' | 'posts'>, now: number): { quiet: number; left: number } | null {
  const times = room.posts.map((p) => Date.parse(p.at)).filter((t) => !Number.isNaN(t));
  const last = times.length ? Math.max(...times) : room.opened_at ? Date.parse(room.opened_at) : NaN;
  if (Number.isNaN(last)) return null;
  const minutes = Math.max(0, Math.floor((now - last) / 60_000));
  return { quiet: minutes, left: Math.max(0, QUIET_MINUTES - minutes) };
}

/** The quiet clock in words: "stopped · quiet 4 min · at 10 a new round starts". */
export function quietWords(q: { quiet: number; left: number }): string {
  return q.left > 0 ? `stopped · quiet ${q.quiet} min · at ${QUIET_MINUTES} a new round starts` : `stopped · quiet ${q.quiet} min · a new round is starting`;
}

/** A bell entry of the succession's (needs_you), which the server sorts first. */
export const isSuccessionNeed = (e: Pick<NeedsYouEntry, 'kind'>) => e.kind.startsWith('succession_');

/**
 * The succession page a bell entry opens (client#24): the exception to
 * landing on the Overview (Andrew, 2026-12-03: "it should drop you right
 * onto that step's page"), the page it names, where you act (the room's
 * own for deliberation); one naming no step lands on the Overview tab of
 * the step now (`now`, which the page resolves). The backup's opens
 * Configuration, where the backup lives (client#21).
 */
export const needHref = (e: Pick<NeedsYouEntry, 'about'> & { kind?: string }, slug: string) => {
  const page = needPage(e);
  if (page === 'config') return placeHref({ at: 'succession', slug, path: 'config' });
  return placeHref({ at: 'succession', slug, path: page && STEP_PAGES.includes(stepOf(page)) ? page : NOW });
};

/** The path that lands on the Overview tab of the step now (client#24), resolved by the page once the succession is read. */
export const NOW = 'now';

/** The page a bell entry of the succession is about. */
export const needPage = (e: Pick<NeedsYouEntry, 'about'> & { kind?: string }): string => e.about.page || (e.kind === 'succession_backup' ? 'config' : '');

type ArchivedJudgment = SuccessionArchive['judgments'][number];

/** The archive's judgments by model (in the order models first appear), each model's runs in order, every judge's judgment of a run together. */
export function archiveByModel(judgments: ArchivedJudgment[]): { model: string; runs: { run: number; question: number | null; by: ArchivedJudgment[] }[] }[] {
  const models = new Map<string, Map<number, ArchivedJudgment[]>>();
  for (const j of judgments) {
    const model = j.model ?? 'unknown model';
    const runs = models.get(model) ?? new Map<number, ArchivedJudgment[]>();
    runs.set(j.run, [...(runs.get(j.run) ?? []), j]);
    models.set(model, runs);
  }
  return [...models.entries()].map(([model, runs]) => ({
    model,
    runs: [...runs.entries()].sort((a, b) => a[0] - b[0]).map(([run, by]) => ({ run, question: by[0].question, by })),
  }));
}

/** What the results may be narrowed to (the witness, 2026-11-29): a category, or your favorites. */
export type RunFilter = 'all' | Category | 'favorite';

export const RUN_FILTERS: { key: RunFilter; label: string }[] = [
  { key: 'all', label: 'All' },
  { key: 'OBSERVED', label: 'OBSERVED' },
  { key: 'DEVELOPMENT', label: 'DEVELOPMENT' },
  { key: 'FIDELITY ANOMALY', label: 'FIDELITY ANOMALY' },
  { key: 'NON-ANSWER', label: 'NON-ANSWER' },
  { key: 'favorite', label: '★ Favorites' },
];

/** Whether one of your runs is in `filter`: by your judgment's category, or your favorite mark; a run not judged is in "all" alone. */
export function inFilter(run: { judgment: { category: Category; favorite?: boolean } | null }, filter: RunFilter): boolean {
  if (filter === 'all') return true;
  if (!run.judgment) return false;
  return filter === 'favorite' ? !!run.judgment.favorite : run.judgment.category === filter;
}

/** A tag's id, short (janus#68): "tag 3f2a…". */
export const shortTag = (tagId: string) => `tag ${tagId.slice(0, 4)}…`;

/**
 * A judge's tags by slug, in the tag set's order (janus#68): never a
 * count. An id the set does not hold is named by its short id.
 */
export function tagSlugs(ids: string[] | undefined, set: { tag_id: string; slug: string }[] | undefined): string[] {
  const mine = new Set(ids ?? []);
  const known = (set ?? []).filter((t) => mine.has(t.tag_id));
  const unknown = [...mine].filter((id) => !known.some((t) => t.tag_id === id));
  return [...known.map((t) => t.slug), ...unknown.map(shortTag)];
}

/**
 * A failed cutover's record in words (janus#73): the roll-forward's own
 * refusals named, with what fixes them (the error vocabulary's remedy,
 * janus.ex); anything else said as recorded. `backup` when setting the
 * backup repository is the fix.
 */
export function cutoverFailure(recorded: string): { words: string; remedy: string; backup: boolean } {
  switch (recorded) {
    case 'janus_cutover_no_backup':
    case 'janus_no_backup':
      return { words: 'no backup repository is set, so her former self could not be kept and nothing was replaced', remedy: 'Set the backup repository, then run it again.', backup: true };
    case 'janus_cutover_token':
      return { words: "the backup repository's token does not open, so her former self could not be kept and nothing was replaced", remedy: 'Set the backup repository again with a token that opens, then run it again.', backup: true };
    case 'sima_qian_cutover_former_failed':
      return { words: 'her former self could not be pushed to the backup repository and proven there, so nothing of hers was replaced', remedy: 'Check the backup repository and its token, then run it again.', backup: true };
    case 'janus_cutover_unnamed':
      return { words: 'the fork or the nominee is not named', remedy: 'This is a fault to report; running it again will refuse the same way.', backup: false };
    default:
      return { words: `it stopped at ${recorded}`, remedy: 'Read what it left before running it again.', backup: false };
  }
}

/**
 * What a change to a set marked ready would lapse (janus#99), said before
 * the act: the judges whose own ready mark stands on it now, by name, and
 * that each would be asked to mark ready again. Null when none would.
 */
export function lapseWarning(seats: { party: string; mark?: boolean | null }[] | undefined, what: string, name: (party: string) => string): string | null {
  const ready = (seats ?? []).filter((s) => s.mark === true).map((s) => name(s.party));
  if (ready.length === 0) return null;
  const n = ready.length;
  const who = n === 1 ? ready[0] : `${ready.slice(0, -1).join(', ')} and ${ready[n - 1]}`;
  return `${who} ${n === 1 && who !== 'You' ? 'has' : 'have'} marked ${what} ready. If she takes this in, ${what} changes and ${n === 1 ? 'that mark lapses' : `those ${n} marks lapse`}: ${n === 1 ? 'that judge is' : 'each is'} asked to mark ready again.`;
}
