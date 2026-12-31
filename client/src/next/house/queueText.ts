import type { WorkThreads } from '../../api/client';
import { canonical, exactRef, parse, ROOT_KINDS, STORED, withExtension } from '../shell/citation';
import type { BacklogEntry, NeedsYouEntry, PausedWorkRun, QueueActivity, QueueCard, QueueDocument, QueueEditEntry, QueueInput, QueueMergeFact, QueueQuestion, QueueQuestionListed, QueueQuestionStatus, QueueReset, QueueResetSeen, QueueTask, ReviewEntry, RunProgress, WorkLine } from '../../api/types';

/** Assignee to the house's name for it. */
export type Names = Record<string, string>;

/** A priority's level, by its number and name (sunna/queue#16, client#59): the Backlog's card, Triage's card and the task's page say it alike. */
const LEVELS: Record<number, string> = { 1: 'Now', 2: 'Next', 3: 'Soon', 4: 'Later', 5: 'Maybe never' };
export const priorityWords = (p?: number | null): string | null => (p ? `${p} ${LEVELS[p]}` : null);

export const pin = (p: string | null) => (p ? `@${p.slice(0, 7)}` : '');

/** A resident's coder (`coder:<id>`) runs on her memories, so it is named as hers (§3). */
export const nameOf = (names: Names, a: string): string => {
  if (a === 'unknown') return 'holder not known yet';
  if (a.startsWith('coder:')) {
    const hers = names[`resident:${a.slice('coder:'.length)}`];
    return hers ? `${hers}'s coder` : 'coder';
  }
  return names[a] ?? a;
};

/** How long ago, in the card's few characters: "2h", "3d". */
export function since(iso: string | null, now = Date.now()): string {
  if (!iso) return '';
  const s = Math.max(0, (now - new Date(iso).getTime()) / 1000);
  if (s < 3600) return `${Math.max(1, Math.round(s / 60))}m`;
  if (s < 86400) return `${Math.round(s / 3600)}h`;
  return `${Math.round(s / 86400)}d`;
}

/** The card's sentence: Review · design/x @a1b2c3 · Task › Project · ready 2h. */
export function sentence(c: QueueCard, names: Names): string {
  const art = c.artifact ? ` · ${c.artifact}${pin(c.approved_pin ?? c.pin)}` : '';
  const state = c.view === 'ready' ? `ready ${since(c.ready_at)}` : c.view;
  return `${c.type[0].toUpperCase()}${c.type.slice(1)}${c.gated ? ' (gated)' : ''}${art} · ${c.task_title} › ${c.project} · ${state} · ${nameOf(names, c.assignee)}`;
}

/** The stuck card's second line, plainly (§1): a block is a stuck step with its reason (sunna#145). */
export function blockerLine(c: QueueCard): string | null {
  if (c.view === 'failed') return `failed: ${c.reason ?? ''}`;
  if (c.view === 'blocked') return `blocked: ${c.reason ?? ''}`;
  return null;
}

export const slugify = (s: string) =>
  s
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 64);

// ---- templates (sunna#83, #88) ----

/** The activity types a review must stand in front of (§6.1), as the server's `gated_types/0`; promote-to-house no longer (sunna#105). */
/** How long ago an instant was, in minutes or hours and minutes. */
const ago = (iso: string, now: number) => {
  const m = Math.max(0, Math.round((now - Date.parse(iso)) / 60_000));
  return m < 60 ? `${m}m` : `${Math.floor(m / 60)}h ${m % 60}m`;
};

/**
 * One live run as the line's views name it (sunna#169): from the line's
 * `runs`, or, from a server before task 27, the one run its `running_*`
 * fields carry, which has no title, space or pause of its own.
 */
export interface LineRun {
  key: string | null;
  /** Its conversation's title (kumbukumbu#136); null from an older server. */
  title: string | null;
  space: string | null;
  task: number | null;
  act: string;
  since: string | null;
  state: 'running' | 'paused';
  paused_at: string | null;
  stale: boolean;
}

/** Her line's live runs, oldest first: every one the server lists, or the one `running_*` names when it lists none (an older server). */
export function liveRuns(q: Pick<WorkLine, 'runs' | 'running_act' | 'running_key' | 'running_since' | 'running_task'>): LineRun[] {
  if (Array.isArray(q.runs))
    return q.runs.map((r) => ({ key: r.key, title: r.title, space: r.space, task: r.task, act: r.act, since: r.since, state: r.state, paused_at: r.paused_at, stale: r.stale }));
  if (!q.running_act) return [];
  return [{ key: q.running_key, title: null, space: null, task: q.running_task, act: q.running_act, since: q.running_since, state: 'running', paused_at: null, stale: false }];
}

/** A run by its title and activity, so two runs, or two runs of one step, never read as one: "Work · #23 · 23.4"; from an older server, "23.4 of task #23". */
export function runName(r: LineRun): string {
  if (r.title) return `${r.title} · ${r.act}`;
  return r.task != null ? `${r.act} of task #${r.task}` : r.act;
}

const STALE = 'stale: its next turn rereads before going on';

/** A run's state and since when, after its name: "running for 1h 5m", "paused for 20m; stale: …". */
export function runState(r: LineRun, now: number = Date.now()): string {
  if (r.state === 'paused') return `paused${r.paused_at ? ` for ${ago(r.paused_at, now)}` : ''}${r.stale ? `; ${STALE}` : ''}`;
  return r.since ? `running for ${ago(r.since, now)}` : 'running';
}

/** One run in a line of her line's view: its name, then its state and since when. */
export const runLine = (r: LineRun, now: number = Date.now()) => `${runName(r)}, ${runState(r, now)}`;

/** Her line in a sentence: each live run apart, or why it rests, or idle. */
export function lineNow(q: Pick<WorkLine, 'runs' | 'running_act' | 'running_key' | 'running_since' | 'running_task' | 'rested'>, now: number = Date.now()): string {
  const runs = liveRuns(q);
  if (runs.length === 0) return q.rested ?? 'idle';
  if (runs.length === 1) return runLine(runs[0], now);
  return `${runs.length} runs: ${runs.map((r) => runLine(r, now)).join('; ')}`;
}

/**
 * A running activity's status line (brain#119): how long the run has
 * gone, its turn and what that turn is doing and for how long, its rounds
 * and tool calls; receipts, never words. The run is named by its title
 * (sunna#169), and a paused one says so and whether it is stale. The
 * line's one `progress` is its oldest run's, so only that run is given it.
 */
export function runNowLine(r: LineRun, progress: Omit<RunProgress, 'turn_ref'> | null | undefined, who: string, now: number = Date.now()): string {
  const name = r.title ? `${r.title} · ${r.act}` : r.act;
  if (r.state === 'paused') return `Now: ${name} paused on ${who}'s line${r.paused_at ? ` for ${ago(r.paused_at, now)}` : ''}${r.stale ? `; ${STALE}` : ''}.`;
  const run = r.since ? `running on ${who}'s line for ${ago(r.since, now)}` : `running on ${who}'s line`;
  const p = progress;
  if (!p) return `Now: ${name} ${run}; its turn has not reported yet.`;
  const doing = p.doing === 'tool' ? `running ${p.tool ?? 'a tool'}` : 'the model answering';
  return `Now: ${name} ${run}. Its turn began ${ago(p.started_at, now)} ago: ${doing} for ${ago(p.since, now)}, ${p.rounds} round${p.rounds === 1 ? '' : 's'}, ${p.calls} tool call${p.calls === 1 ? '' : 's'}.`;
}

/**
 * The live runs on her line holding one step (sunna#169), oldest first,
 * each with the turn progress the line reports for it: the line's one
 * `progress` is its oldest run's (`running_*`), so the others have none.
 * A queue's own runs only: in the house a succession workspace's are left
 * out, and the other way about; from an older server, the one run,
 * matched by its activity alone.
 */
export function runsHolding(q: WorkLine, act: string, inHouse: boolean): { run: LineRun; progress: RunProgress | null }[] {
  return liveRuns(q)
    .map((run, i) => ({ run, progress: i === 0 ? (q.progress ?? null) : null }))
    .filter(({ run }) => run.act === act && (run.space === null || (run.space === 'house') === inHouse));
}

/**
 * The runs a stop paused, as the work-stopped entry lists them (brain#167):
 * read where the server sends them, an empty list from one that sends none.
 */
export function pausedRuns(entry: NeedsYouEntry): PausedWorkRun[] {
  const runs = (entry.about as { runs?: unknown }).runs;
  return Array.isArray(runs) ? (runs as PausedWorkRun[]) : [];
}

/**
 * The runs the stops resting her line failed, oldest first, as the
 * work-stopped entry lists them (brain#167): a later stop joins the entry
 * rather than making another; an empty list from a server that sends none.
 */
export function stoppedRuns(entry: NeedsYouEntry): Array<PausedWorkRun & { by?: string | null }> {
  const runs = (entry.about as { stopped?: unknown }).stopped;
  return Array.isArray(runs) ? (runs as Array<PausedWorkRun & { by?: string | null }>) : [];
}

/** Whether an activity was blocked for running out of runs (sunna#106): its runs, given back on its task, open it again. */
export const outOfRuns = (a: { view: string; reason: string | null }) => a.view === 'blocked' && (a.reason ?? '').startsWith('out of runs');

export const GATED = ['send', 'publish', 'spend', 'merge'];

/** The activity types that act on a named artifact, as the server's `artifact_types/0`. */
export const ARTIFACT_BOUND = [...GATED, 'promote-to-house'];

/** The types a resident's coder builds (sunna#117, #121), resolve-conflicts with the implement (sunna#198): held by one, or nobody yet, never a member. */
export const BUILDS = ['implement', 'resolve-conflicts'];

/** The roles a template's activity is held by, resolved to members when a task opens. */
export const ROLES = ['author', 'witness', 'peer', 'builder', 'unknown'] as const;

/** One activity of a template as the editor holds it. */
export interface TemplateSpec {
  /** What every task made from the template calls it (sunna#90). */
  name: string;
  type: string;
  /** Who holds it in every task made from the template (sunna#93): a member, a coder, or unknown. */
  assignee?: string | null;
  /** A holder by role (sunna#150): resolved from the task's roles as it opens. */
  role?: string | null;
  artifact?: string | null;
  destination?: string | null;
  action?: string | null;
  optional?: boolean;
  throwback?: string | null;
  /** Its activity plugin, `<key>@<version>` (sunna/queue#27); none resolves by its verb. */
  plugin?: string | null;
  /** The values it gives its plugin's settings (sunna/queue#36); on a step held by each resident, `each` gives each one's own. */
  settings?: StepSettings | null;
}

/** A template step's settings: name to value, and on a step held by each resident, `each`, assignee to name to value. */
export type StepSettings = Record<string, unknown> & { each?: Record<string, Record<string, unknown>> };

/** "2.1": layer 2's first activity, the position a throwback names. */
export const position = (layer: number, index: number) => `${layer + 1}.${index + 1}`;

/**
 * What the server will refuse, said before saving (the shape rule, §6.1):
 * an activity on an artifact needs its slot; a gated one, in the layer directly
 * before it, a review of the same slot naming its destination and
 * action; a throwback names an activity in an earlier layer. One line per
 * problem, by position.
 */
export function templateProblems(layers: TemplateSpec[][]): string[] {
  const problems: string[] = [];
  if (layers.length === 0) problems.push('A template needs at least one layer.');
  layers.forEach((layer, i) => {
    if (layer.length === 0) problems.push(`Layer ${i + 1} is empty.`);
    layer.forEach((s, j) => {
      const at = position(i, j);
      if (!s.name.trim()) problems.push(`${at} needs a name.`);
      if (!s.type.trim()) problems.push(`${at} needs a verb.`);
      if (ARTIFACT_BOUND.includes(s.type) && !s.artifact) problems.push(`${at} (${s.type}) needs an artifact slot.`);
      // Who builds (sunna#117, #121): an implement is held by a resident's coder or nobody yet, never a member.
      if (BUILDS.includes(s.type) && s.assignee && !s.assignee.startsWith('coder:') && s.assignee !== 'unknown') problems.push(`${at} (${s.type}) is held by a member; give it to a resident's coder, or not known yet.`);
      if (GATED.includes(s.type)) {
        const before = i > 0 ? layers[i - 1] : [];
        const reviewed = before.some((r) => r.type === 'review' && (r.artifact ?? null) === (s.artifact ?? null) && (r.destination ?? null) === (s.destination ?? null) && r.action === s.type);
        if (!reviewed) problems.push(`${at} (${s.type}) needs a review of the same artifact, for ${s.type}${s.destination ? ` to ${s.destination}` : ''}, in the layer before it.`);
      }
      if (s.throwback) {
        const [l] = s.throwback.split('.').map(Number);
        if (!(l >= 1 && l <= i)) problems.push(`${at}'s throwback ${s.throwback} is not an earlier activity.`);
      }
    });
  });
  return problems;
}

// ---- the redesign (sunna#90, #91; design/document-threads.md) ----

/** An activity's name is its template's (sunna#90); an old task's activity, opened before names, shows its type. */
export const actName = (a: { name?: string | null; type: string }) => a.name?.trim() || a.type;

/** Each type's glyph in the drawn layers. */
const GLYPHS: Record<string, string> = {
  draft: '✎',
  review: '◉',
  'promote-to-house': '↥',
  promote: '↥',
  deliver: '→',
  implement: '⌘',
  merge: '⇢',
  send: '✉',
  publish: '⇪',
  spend: '¤',
  'decision-transfer': '⇄',
  question: '?',
  release: '⇡',
  'resolve-conflicts': '⋈',
};
export const glyph = (type: string) => GLYPHS[type] ?? '•';

/** What approving a review lets happen, by the gated action it names. */
export const LETS: Record<string, string> = { 'promote-to-house': 'it be shared', merge: 'it be merged', send: 'it be sent', publish: 'it be published', spend: 'it be spent' };

/**
 * Who an activity can be held by (sunna#93, #117): each member, the Claude
 * Code of each resident who has one attached, and not known yet; an
 * implement only by such a coder, or nobody yet. Fixed in a
 * template: never who opens the task.
 */
export function holderChoices(members: { assignee: string; kind: string; name: string; builder?: boolean }[], type?: string): { value: string; label: string }[] {
  const people = type && BUILDS.includes(type) ? [] : members.map((m) => ({ value: m.assignee, label: m.name }));
  const builders = members.filter((m) => m.kind === 'resident' && m.builder).map((m) => ({ value: `coder:${m.assignee.slice('resident:'.length)}`, label: `${m.name}'s coder` }));
  return [...people, ...builders, { value: 'unknown', label: 'not known yet' }];
}

/** A template activity's holder in words: its member, or the role a task resolves as it opens (sunna#150). */
export function holderWords(s: { assignee?: string | null; role?: string | null }, names: Names): string {
  if (s.assignee) return nameOf(names, s.assignee);
  return `by role: ${ROLE_WORDS[s.role ?? 'unknown'] ?? s.role}, resolved when a task opens`;
}

/** A template's roles in words, as the editor offers them. */
export const ROLE_WORDS: Record<string, string> = {
  author: 'the task owner',
  witness: 'the witness',
  peer: 'a resident other than the author, chosen at opening',
  builder: "the owner's attached coder",
  resident: 'a resident the opener or the schedule names',
  'each-resident': 'each resident, one step each',
  unknown: 'not known yet',
};

/** The roles a template step may be held by (sunna#150, sunna/queue#36), as the editor offers them: values `role:<name>`. */
export const TEMPLATE_ROLES = ['author', 'witness', 'peer', 'builder', 'resident', 'each-resident'] as const;

/** The roles a new task's form chooses holders for (sunna#150), in the order it asks. */
export const OPENING_ROLES = ['author', 'peer', 'witness', 'builder'] as const;
export type OpeningRole = (typeof OPENING_ROLES)[number];

type Member = { assignee: string; kind: string; name: string; builder?: boolean };

/** The roles a template's activities are held by: those with no member named, the task resolving them as it opens (sunna#150). */
export function templateRoles(layers: { assignee?: string | null; role?: string | null }[][]): OpeningRole[] {
  const used = new Set(layers.flat().filter((s) => !s.assignee && s.role).map((s) => s.role));
  return OPENING_ROLES.filter((r) => used.has(r));
}

/**
 * Who each role resolves to when nothing is chosen, as the server does
 * (sunna#150, QueueTemplates.resolve): the author the owner; the witness
 * the household's first witness; the reviewing resident the one resident
 * other than the author, unknown when there are none or several; the
 * builder the owner's attached coder, unknown otherwise. The server
 * resolves; this only names its default on the form.
 */
export function defaultHolders(members: Member[], owner: string): Record<OpeningRole, string> {
  const others = members.filter((m) => m.kind === 'resident' && m.assignee !== owner);
  const own = members.find((m) => m.assignee === owner);
  return {
    author: owner,
    peer: others.length === 1 ? others[0].assignee : 'unknown',
    witness: members.find((m) => m.kind === 'witness')?.assignee ?? 'unknown',
    builder: own && own.kind === 'resident' && own.builder ? `coder:${own.assignee.slice('resident:'.length)}` : 'unknown',
  };
}

/** The holders a role may be given at opening: members for the author, residents other than the author to review, the witnesses, and attached coders or nobody yet to build. */
export function openingChoices(role: OpeningRole, members: Member[], author: string): { value: string; label: string }[] {
  switch (role) {
    case 'author':
      return members.map((m) => ({ value: m.assignee, label: m.name }));
    case 'peer':
      return members.filter((m) => m.kind === 'resident' && m.assignee !== author).map((m) => ({ value: m.assignee, label: m.name }));
    case 'witness':
      return members.filter((m) => m.kind === 'witness').map((m) => ({ value: m.assignee, label: m.name }));
    case 'builder':
      return [...holderChoices(members, 'implement').filter((c) => c.value !== 'unknown'), { value: 'unknown', label: 'nobody yet' }];
  }
}

/** The roles a new task sends: only those changed from automatic (sunna#150); none when nothing changed. */
export function chosenRoles(chosen: Partial<Record<OpeningRole, string>>): Record<string, string> | undefined {
  const picked = Object.entries(chosen).filter(([role, v]) => role !== 'author' && v);
  return picked.length ? Object.fromEntries(picked) : undefined;
}

/** The types offered when an activity is written; whatever else a task holds stays as it is. */
export const TYPES = ['draft', 'review', 'decision-transfer', 'implement', 'resolve-conflicts', 'deliver', 'promote-to-house', 'merge', 'send', 'publish', 'release'];

export type LayerState = 'done' | 'open' | 'later';

export interface DrawnActivity {
  id: string;
  name: string;
  type: string;
  glyph: string;
  assignee: string;
  view: string;
  gated: boolean;
  slot: string | null;
  surfaceAdditions?: string[];
  surfaceAdditionsBy?: string | null;
  /** A review waived, not approved (sunna#180): its box says so. */
  waived?: boolean;
}

export interface DrawnLayer {
  n: number;
  state: LayerState;
  label: string;
  acts: DrawnActivity[];
}

/**
 * A task's layers as the page draws them: numbered from 1, each done,
 * open or later, the one after the open layer saying what it waits for,
 * and each activity by its name, glyph, holder and state.
 */
export function drawLayers(layers: QueueActivity[][], open: number | null): DrawnLayer[] {
  return layers.map((layer, i) => {
    const state: LayerState = open === null || i < open ? 'done' : i === open ? 'open' : 'later';
    const label = state === 'done' ? 'done' : state === 'open' ? 'open now' : i === (open ?? -2) + 1 ? `opens when layer ${i} is done` : 'later';
    return {
      n: i + 1,
      state,
      label,
      acts: layer.map((a) => ({ id: a.act_id, name: actName(a), type: a.type, glyph: glyph(a.type), assignee: a.assignee, view: a.view, gated: a.gated, slot: a.slot, surfaceAdditions: a.surface_additions, surfaceAdditionsBy: a.surface_additions_by, waived: !!a.waived_by })),
    };
  });
}

const FINISHED = new Set(['done', 'skipped']);

/**
 * A person's place in a task (the witness, 2026-11-29: the backlog is
 * the queue for everyone, filtered by person): their move when an
 * activity of theirs in the open layer is ready or active, later when
 * they hold something unfinished further on (or blocked), none when
 * nothing of theirs is left.
 */
export type Standing = 'move' | 'later' | null;

export function standingOf(task: QueueTask | undefined, cards: QueueCard[], holders: string[]): Standing {
  const theirs = cards.filter((c) => c.task === task?.number && holders.includes(c.assignee) && !FINISHED.has(c.view));
  if (theirs.length === 0) return null;
  const open = task?.open_layer ?? null;
  return theirs.some((c) => c.layer === open && (c.view === 'ready' || c.view === 'active')) ? 'move' : 'later';
}

/** A backlog entry as a filtered view shows it: its rank in the whole backlog, and its tasks shown, each with theirs. */
export type ShownEntry = { entry: BacklogEntry; i: number; rank: string; tasks: { n: number; rank: string }[] };

/**
 * The backlog for one view (the witness, 2026-11-29): everyone's, or the
 * tasks a person holds unfinished work in (a resident's coder
 * counting as hers), narrowed by project. Ranks stay the whole
 * backlog's, so 2.3 means the same in every view; a batch with nothing
 * shown is left out.
 */
export function backlogFor(entries: BacklogEntry[], tasks: Map<number, QueueTask>, cards: QueueCard[], whose: string, project: string, filter: StepFilter = NO_FILTER): ShownEntry[] {
  const holders = whose === 'all' ? null : holdersOf(whose);
  const shows = (n: number) =>
    (!project || tasks.get(n)?.project === project) &&
    (holders === null || standingOf(tasks.get(n), cards, holders) !== null) &&
    hasLabels(tasks.get(n), filter.labels, filter.known) &&
    (filter.status === null || matchesStatus(tasks.get(n), cards, filter.status, holders));
  const narrowed = holders !== null || project !== '' || filter.labels.length > 0 || filter.status !== null;
  return entries.flatMap((entry, i): ShownEntry[] => {
    const rank = String(i + 1);
    if (entry.kind === 'task') return shows(entry.number) ? [{ entry, i, rank, tasks: [{ n: entry.number, rank }] }] : [];
    const shown = entry.tasks.map((n, j) => ({ n, rank: `${rank}.${j + 1}` })).filter((t) => shows(t.n));
    // An empty batch stays at its rank only in the whole, unfiltered backlog.
    return shown.length > 0 || !narrowed ? [{ entry, i, rank, tasks: shown }] : [];
  });
}

/**
 * The open tasks waiting on input that the Backlog's entries do not hold:
 * one in triage, until it is accepted (sunna/queue#6), and one a schedule
 * opened, with no backlog place (sunna/checkins#3). The header's count is
 * the server's and counts them (sunna/queue#48), so the filter the count
 * opens lists them apart, after Whose, Project and Label; only under
 * Status waiting on input, the one view the count opens (client#61).
 */
export function outsideBacklog(entries: BacklogEntry[], tasks: Map<number, QueueTask>, whose: string, project: string, filter: StepFilter): QueueTask[] {
  if (filter.status !== 'input') return [];
  const held = new Set(entries.flatMap((e) => (e.kind === 'batch' ? e.tasks : [e.number])));
  const holders = whose === 'all' ? null : holdersOf(whose);
  return [...tasks.values()].filter(
    (t) =>
      t.status === 'open' &&
      !held.has(t.number) &&
      (!project || t.project === project) &&
      (holders === null || holders.includes(t.owner)) &&
      hasLabels(t, filter.labels, filter.known) &&
      matchesStatus(t, [], 'input', holders),
  );
}

/** Why a task waiting on input is not in the Backlog, in words. */
export const outsideWords = (t: QueueTask) => (t.triage === 'open' ? 'in triage, not yet in the backlog' : t.schedule ? 'opened by a schedule, which has no backlog place' : 'in no backlog entry');

/** The Backlog's Status choices (screen:next-house, *Label and Status filters*): the step views, the task's open mark, and waiting on input (client#61). */
export const STATUSES = ['ready', 'active', 'listening', 'waiting', 'blocked', 'failed', 'questionable', 'input'] as const;

/** A Status choice as the control says it: `input` is waiting on input (client#61), every other its own word. */
export const statusWords = (status: string) => (status === 'input' ? 'waiting on input' : status);

/**
 * One thing a task waits on from a person (sunna/queue#48, client#61), in
 * the house's words: who answers, then what (`Andrew: 198.8/q3`), or
 * triage's (`triage: #212 holds 198.8's finish`). The server says what
 * waits and on whom; this only names them.
 */
export function inputWords(e: QueueInput, names: Names): string {
  switch (e.kind) {
    case 'question':
      return `${e.who ? nameOf(names, e.who) : 'its answerer'}: ${e.question ?? e.act ?? ''}`;
    case 'triage':
      return `triage: #${e.task} holds ${e.act}'s finish`;
    case 'mark':
      return `${e.who ? nameOf(names, e.who) : 'a witness'}: its questionable mark`;
    case 'spin_off':
      return `triage: its spin-off #${e.task}`;
  }
}

/** Label and Status as the Backlog applies them after Whose and Project: every chosen label, and one status or none. `known` is the house's label set; a label outside it matches nothing. */
export type StepFilter = { labels: string[]; status: string | null; known: Set<string> | null };
export const NO_FILTER: StepFilter = { labels: [], status: null, known: null };

/** A task carries every chosen label (several AND); a label the house does not know matches nothing. */
export function hasLabels(task: QueueTask | undefined, labels: string[], known: Set<string> | null): boolean {
  return labels.every((l) => (known === null || known.has(l)) && !!task?.labels?.includes(l));
}

/**
 * A task matches a status (screen:next-house): questionable by its open
 * mark, whatever its steps; any other by an activity in its open layer
 * with that view as the queue records it, a question never counting as a
 * step. Under a person only her own open-layer steps count (her coder's
 * counting as hers); a task between steps matches no status, and a value
 * not among the choices matches nothing.
 */
export function matchesStatus(task: QueueTask | undefined, cards: QueueCard[], status: string, holders: string[] | null): boolean {
  if (!task || !(STATUSES as readonly string[]).includes(status)) return false;
  if (status === 'questionable') return !!task.mark;
  // Waiting on input is the server's read on the task (sunna/queue#48), never derived from the steps here.
  if (status === 'input') return (task.input ?? []).length > 0;
  if (task.open_layer === null) return false;
  return cards.some((c) => c.task === task.number && c.layer === task.open_layer && c.type !== 'question' && c.view === status && (holders === null || holders.includes(c.assignee)));
}

/** How many tasks a view shows, counted over its shown entries. */
export const shownCount = (shown: ShownEntry[]) => shown.reduce((n, e) => n + e.tasks.length, 0);

/**
 * Whose queue a view shows (the witness, 2026-11-23: "a way to view each
 * household member's queue"): the member, and for a resident her Claude
 * Code too, whose work is hers.
 */
export function holdersOf(assignee: string): string[] {
  return assignee.startsWith('resident:') ? [assignee, `coder:${assignee.slice('resident:'.length)}`] : [assignee];
}

/** A blocked step's line: "Blocked: waiting on a word from Andrew". */
export function blockedLine(c: QueueCard): string {
  return `Blocked: ${c.reason ?? ''}`;
}

// A queue's citations are the server's, stored: read through the grammar
// (apsu#63, client#38) with any kind word a document's, never by
// patterns of their own.

/** A citation's pin, if it has one: `lily:design/x.md@4e1c9a2` is pinned at 4e1c9a2. A malformed pin is none. */
export const pinOf = (citation: string) => parse(citation, STORED)?.pin ?? null;

/** A citation as written without its pin; anything the grammar doesn't read, as it is. */
export const unpinned = (citation: string) => {
  const o = parse(citation, STORED);
  return o && !o.malformed ? o.bare : citation;
};

/** Where a citation's words are read: the house's repository, or a resident's library by her slug; `server` when it names one. */
export type Place = { house: true; slug: string; path: string; server?: string } | { house: false; slug: string; path: string; server?: string };

/** A house's document or thread, or a resident's document; null for a record, a succession's, code, or no citation. */
export function placeOf(citation: string): Place | null {
  const o = parse(citation, STORED);
  if (!o || !o.scope || o.malformed) return null;
  const server = o.server ? { server: o.server } : {};
  if (o.form === 'house') return { house: true, slug: o.scope.slice('house/'.length), path: o.kind === 'thread' ? `threads/${o.ref}` : o.ref, ...server };
  if (o.form !== 'resident' || STORED.records.has(o.kind)) return null;
  return { house: false, slug: o.scope, path: ROOT_KINDS.includes(o.kind) ? o.ref : `${o.kind}/${o.ref}`, ...server };
}

/** A resident's file is cited with or without its `.md`; the library reads it with. */
export const withMd = (path: string) => withExtension(path);

/** A task's documents as its page lists them: each with its role, an unfilled slot saying "not yet". */
export function documentRows(docs: QueueDocument[]): { key: string; role: string; citation: string | null; shown: string; attached: boolean }[] {
  return docs.map((d) => ({ key: d.key, role: d.key.startsWith('slot:') && !d.citation ? d.key.slice(5) : d.role, citation: d.citation, shown: d.citation ?? 'not yet', attached: d.attached }));
}

/**
 * The roles a document can take on a task: each slot still empty (filling
 * it gives its activities this document to work on), then a source.
 */
export function roleChoices(docs: QueueDocument[]): { role: string; fills: boolean; label: string }[] {
  const empty = docs.filter((d) => d.key.startsWith('slot:') && !d.citation).map((d) => d.key.slice(5));
  return [...new Set(empty)].map((role) => ({ role, fills: true, label: `its ${role}` })).concat([{ role: 'source', fills: false, label: 'a source' }]);
}

/**
 * What adding (or removing) an activity does to the task's template
 * (sunna#90): the first change forks it for this task; a task already
 * forked runs its own copy; a task with no template has none to fork.
 */
export function forkNote(task: Pick<QueueTask, 'number' | 'template' | 'forked'>): string | null {
  if (!task.template) return null;
  if (task.forked) return `Task #${task.number} already runs its own copy, ${task.template} · #${task.number}; the change stays in it.`;
  return `Adding an activity forks ${task.template} for this task. Task #${task.number} then runs its own copy, named ${task.template} · #${task.number}; the template itself doesn't change.`;
}

/** "from the doc-to-pr template", or "forked from doc-to-pr" once its layers were edited. */
export const fromLine = (task: Pick<QueueTask, 'template' | 'forked'>) => (task.template ? (task.forked ? `forked from ${task.template}` : `from the ${task.template} template`) : 'written for this task');

export type PostKind = 'mine' | 'theirs' | 'platform';

/**
 * Whose a thread's post is, for its bubble: a platform or job line (a
 * review's decision is one, seshat#110) stands apart; a witness's is
 * yours unless it names another witness; a resident's is hers.
 */
export function postKind(meta: Record<string, string | undefined>, accountId?: string): PostKind {
  const kind = meta.by_kind;
  if (kind === 'platform' || kind === 'job') return 'platform';
  if (kind === 'witness') return accountId && meta.by_id && meta.by_id !== accountId ? 'theirs' : 'mine';
  return 'theirs';
}

/**
 * A task's whole arrangement after one change, as the layer edit takes
 * it (sunna#85): every activity by its id where it stands, the changed
 * one taken out and, unless it is removed (`to` null), put back at layer
 * `to` (0-based; past the last, a new layer) as `entry`. A layer left
 * empty goes.
 */
export function rearranged(layers: { act_id: string }[][], change: { id: string | null; to: number | null; entry: QueueEditEntry | null }): QueueEditEntry[][] {
  const from = change.id === null ? -1 : layers.findIndex((l) => l.some((a) => a.act_id === change.id));
  const out: QueueEditEntry[][] = layers.map((l, i) =>
    l.flatMap((a) => (a.act_id !== change.id ? [{ id: a.act_id }] : i === change.to && change.entry ? [change.entry] : [])),
  );
  if (change.to !== null && change.entry && change.to !== from) {
    if (change.to >= out.length) out.push([change.entry]);
    else out[change.to] = [...out[change.to], change.entry];
  }
  return out.filter((l) => l.length > 0);
}

/**
 * A task's document changed for another (the witness, 2026-11-23: a task
 * named her file where the document was the house's): every pending
 * activity working on it works on the new one instead; started work
 * keeps what it worked on. The arrangement for one layer edit, and how
 * many it changes.
 */
export function replacedDocument(layers: { act_id: string; artifact: string | null; status: string }[][], oldKey: string, citation: string): { arrangement: QueueEditEntry[][]; changed: number } {
  let changed = 0;
  const key = (c: string | null) => unpinned((c ?? '').trim());
  const arrangement = layers.map((l) =>
    l.map((a) => {
      if (a.status === 'pending' && a.artifact && key(a.artifact) === oldKey) {
        changed += 1;
        return { id: a.act_id, artifact: citation } as QueueEditEntry;
      }
      return { id: a.act_id } as QueueEditEntry;
    }),
  );
  return { arrangement, changed };
}

const LISTEN_KINDS: Record<string, string> = { research: 'research', oracle: 'oracle question', external: 'external source', reply: 'a reply to letter' };

/** What a listening step waits for and until when (sunna#216), in the server's words: `research #12 or a reply to letter #40 until 2026-10-27 12:00 UTC`. */
export function listenWords(l: NonNullable<QueueCard['listen']>): string {
  const what = l.events.map((e) => `${LISTEN_KINDS[e.kind] ?? e.kind} #${e.number}`).join(' or ');
  return `${what} until ${l.deadline_at.slice(0, 10)} ${l.deadline_at.slice(11, 16)} UTC`;
}

/**
 * Where a card's step stands (the witness, 2026-11-23: "task cards should
 * show the current status of the current activity"): its view in words,
 * since when, and for a resident's step what her line is doing about it.
 */
export function stepStatus(c: Pick<QueueCard, 'view' | 'reason' | 'ready_at' | 'updated_at' | 'line' | 'type'> & Partial<Pick<QueueCard, 'awaiting_merge' | 'awaiting_release' | 'handed_off' | 'assignee' | 'task_waits' | 'taken_at' | 'slot_wait' | 'listen'>>, now = Date.now()): string {
  const ago = (iso: string | null | undefined) => (iso ? ` ${since(iso, now)} ago` : '');
  // An approved PR review waits on its merge (sunna#118, #148).
  if (c.awaiting_merge) return `awaiting merge${ago(c.updated_at)}`;
  // A release waits on main (sunna#161): the platform settles it.
  if (c.awaiting_release) return `waits on the release into main${ago(c.updated_at)}`;
  // Its task waits on another (sunna#144): information, never a lock.
  if (c.view === 'ready' && c.task_waits && c.task_waits.length > 0) return `waits on ${c.task_waits.map((t) => `task #${t.number}`).join(', ')}`;
  // Past its class's cap, her coder's step waits for a slot, neither ready nor blocked (sunna#215).
  if (c.view === 'ready' && c.slot_wait) return c.slot_wait.words;
  // A coder's step waits on its resident's handoff, then on it (sunna#117).
  if (c.view === 'ready' && c.assignee?.startsWith('coder:')) return c.handed_off ? `handed over${ago(c.updated_at)}; waiting on her coder` : `ready${ago(c.ready_at)} · waiting on her handoff`;
  switch (c.view) {
    case 'blocked':
      return `blocked${c.reason ? `: ${c.reason}` : ''}`;
    case 'failed':
      return `failed${c.reason ? `: ${c.reason}` : ''}`;
    case 'waiting':
      return 'waiting on an earlier layer';
    // Her own step, waiting for named arrivals (sunna#216): no run, no place.
    case 'listening':
      return c.listen ? `listening for ${listenWords(c.listen)}` : 'listening';
    case 'active': {
      // Tenure from its latest take, liveness from the line alone (sunna#148).
      if (c.line?.state === 'running') return `running since${ago(c.line.since)}`;
      const held = c.taken_at ? `taken${ago(c.taken_at)}` : `active since${ago(c.ready_at)}`;
      if (c.line?.state === 'resting') return `${held} · resting${c.line.reason ? `: ${c.line.reason}` : ''}`;
      return held;
    }
    case 'ready': {
      const head = c.type === 'review' ? `ready for review${ago(c.ready_at)}` : `ready${ago(c.ready_at)}`;
      if (!c.line) return head;
      if (c.line.state === 'running') return `${head} · starting now`;
      if (c.line.state === 'busy') return `${head} · after ${c.line.other}`;
      return c.line.reason ? `${head} · line ${c.line.reason}` : head;
    }
    default:
      return c.view;
  }
}

/** Yesterday in the viewer's zone, as YYYY-MM-DD: a backfill runs through days before today. */
export function yesterday(now = new Date()): string {
  const d = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

/** Every domain a resident's agreement declares, his and hers (2026-11-24): what a backfill names. */
export function declaredLists(agreement: { persons?: { witness: string | null; resident: string }; domains?: { person: string; domain: string }[] } | undefined): { his: string[]; hers: string[] } {
  const declared = agreement?.domains ?? [];
  const persons = agreement?.persons;
  const of = (person: string | null | undefined) => [...new Set(declared.filter((d) => person && d.person === person).map((d) => d.domain))].sort();
  return { his: of(persons?.witness), hers: of(persons?.resident) };
}

/** A resident's backfill in a line: where it runs, or none. */
export function backfillLine(s: { day: string; pass: string; turn: number; to: string } | null): string {
  if (!s) return 'no backfill running';
  return `running ${s.pass} for ${s.day}${s.turn > 1 ? ` (turn ${s.turn})` : ''}, through ${s.to}`;
}


/** What a move on the task page allows, or why not (sunna#131, #132). */
export type Verdict = { ok: true } | { ok: false; why: string };

type Placed = { act_id: string; status: string; awaiting_merge?: boolean; reopen_refused?: string | null };

const finishedOrDecided = (a: Placed) => a.status === 'done' || a.status === 'skipped' || a.awaiting_merge === true;
const layerOf = (layers: Placed[][], id: string) => layers.findIndex((l) => l.some((x) => x.act_id === id));
const pastWords = (ids: string[], id: string) => `${ids.join(', ')} after ${id} ${ids.length === 1 ? 'has' : 'have'} finished or been decided`;

/** The activities in later layers that finished or were decided (sunna#132): what a reopen or a move cannot pass. */
export function movedPast(layers: Placed[][], id: string): string[] {
  const at = layerOf(layers, id);
  return at < 0 ? [] : layers.slice(at + 1).flat().filter(finishedOrDecided).map((x) => x.act_id);
}

/** What a reopen or a move sends back to waiting: later work taken, blocked or failed. */
export function returnedAfter(layers: Placed[][], id: string): string[] {
  const at = layerOf(layers, id);
  return at < 0 ? [] : layers.slice(at + 1).flat().filter((x) => ['active', 'blocked', 'failed'].includes(x.status)).map((x) => x.act_id);
}

/** Whether a done or skipped activity reopens (sunna#116, #132, sunna/queue#33): its plugin allows it, as the server reads it, and nothing after it has finished or been decided. */
export function reopenVerdict(layers: Placed[][], id: string): Verdict {
  const why = layers.flat().find((x) => x.act_id === id)?.reopen_refused;
  if (why) return { ok: false, why: `${id} cannot be reopened: ${why}` };
  const past = movedPast(layers, id);
  return past.length ? { ok: false, why: pastWords(past, id) } : { ok: true };
}

/** Whether an activity moves to a layer of its own (sunna#131), naming the check that refuses it, as the server does. */
export function ownLayerVerdict(layers: Placed[][], id: string, taskOpen: boolean): Verdict {
  const at = layerOf(layers, id);
  const a = at < 0 ? undefined : layers[at].find((x) => x.act_id === id);
  if (!a) return { ok: false, why: `there is no ${id} on the task` };
  if (!taskOpen) return { ok: false, why: 'the task is not open' };
  if (a.status === 'done') return { ok: false, why: `${id} is done; running finished work again is a reopen first` };
  if (layers[at].length === 1) return { ok: false, why: `${id} is alone in its layer already` };
  const past = movedPast(layers, id);
  if (past.length) return { ok: false, why: pastWords(past, id) };
  return { ok: true };
}

/** The confirm a move that sends later work back says first (sunna#131, #132). */
export function laterWorkWords(layers: Placed[][], id: string): string {
  const back = returnedAfter(layers, id);
  return back.length ? `Later work returns to waiting: ${back.join(', ')}.` : 'Later work returns to waiting.';
}

// ---- a merge's review and its pull request (sunna#139–#142) ----

/**
 * Whether a citation names a pull request (sunna#212): the code scope's
 * `github/<owner>/<repo>:pr/<n>`, its address, or the legacy
 * `github:pr/<n>`, read through the grammar, unpinned and unanchored.
 */
export const isPrCitation = (c: string | null | undefined): boolean => {
  const o = parse(c, STORED);
  return !!o && o.form === 'code' && o.kind === 'pr' && !o.pin && !o.anchor && !o.malformed;
};

/** The spellings a pull request's field takes (sunna#212), as its label names them. */
export const PR_SPELLINGS = 'github/<owner>/<repo>:pr/<n>, its address, or github:pr/<n>';

/** The full form a pull request's citation is stored as, `github/<owner>/<repo>:pr/<n>`; null when it is none, or the legacy form whose repository only the server knows. */
export function prStored(c: string | null | undefined): string | null {
  const o = parse(c, STORED);
  if (!o || !isPrCitation(c)) return null;
  const full = canonical(o, null);
  return 'ok' in full ? full.ok : null;
}

type Reviewish = { type: string; action: string | null; status: string; artifact: string | null; awaiting_merge?: boolean };

/** A review whose approval lets a merge, not yet finished: a pull request may be attached to it (sunna#139). */
export const takesPr = (a: Reviewish) => a.type === 'review' && a.action === 'merge' && a.status !== 'done' && a.status !== 'skipped';

/** A merge's review that names no pull request: what its approval would wait on, the platform could never see (sunna#140). */
export const wantsPr = (a: Reviewish) => takesPr(a) && !isPrCitation(a.artifact);

/**
 * An approved review waiting on its merge, in words (sunna#118, #140):
 * the pull request it waits for, or, when what it names is no pull
 * request, that it is waiting on a merge it cannot see. Null otherwise.
 */
export function mergeWait(a: { artifact: string | null; awaiting_merge?: boolean; waived_by?: string | null }, names: Names = {}): string | null {
  if (!a.awaiting_merge) return null;
  // A waiver is never an approval (sunna#180): it waits on its merge all the same.
  const head = a.waived_by ? `Waived by ${nameOf(names, a.waived_by)}` : 'Approved';
  return isPrCitation(a.artifact) ? `${head} · waiting for ${a.artifact} to merge` : `${head}, but waiting on a merge it can't see: attach the PR`;
}

/**
 * A waived review in words (sunna#180, #181): who waived it, and the
 * decision whose standing waiver it came under. Never "Approved": a
 * waiver approves nothing. Null when it was not waived.
 */
export function waivedLine(a: { waived_by?: string | null; waived_from?: string | null }, names: Names): string | null {
  if (!a.waived_by) return null;
  const from = a.waived_from === 'task' ? ' under the standing waiver on the task' : a.waived_from ? ` under the standing waiver from ${a.waived_from}` : '';
  return `Waived by ${nameOf(names, a.waived_by)}${from}`;
}

/**
 * The platform's line for why a merge's review into staging is not
 * merged yet (sunna#182), while the review is ready or active; null
 * otherwise.
 */
export const mergeGate = (a: { view: string; merge_gate?: string | null }): string | null => (a.view === 'ready' || a.view === 'active' ? (a.merge_gate ?? null) : null);

type HistoryRow = { act_id: string | null; what: string; outcome: string | null; pin: string | null; note: string | null; actor_id: string | null; actor_kind: string };

/**
 * A task's history row in words: its activity, what happened and the
 * outcome, the pin, who, and the note. A waiver's outcome is its own
 * word (sunna#180); a standing waiver names the reviewer whose later
 * reviews it waives (sunna#181); the platform's auto-merge says what
 * held it or what it merged (sunna#182).
 */
export function historyLine(h: HistoryRow, names: Names): string {
  // A reset is one event, read as the reset it was (sunna#206): "template reset", "document reset".
  if (h.what === 'reset') return historyLine({ ...h, what: h.outcome === 'documents' ? 'document reset' : `${h.outcome ?? 'a'} reset`, outcome: null }, names);
  const reasoned = h.what === 'auto-merge held' || h.what === 'returned' || h.what === 'merge refused';
  const outcome = (h.what === 'standing waiver' || h.what === 'standing waiver withdrawn') && h.outcome ? `for ${nameOf(names, h.outcome)}` : reasoned && h.outcome ? `(${h.outcome.replace(/_/g, ' ')})` : h.outcome === h.what ? null : h.outcome;
  const head = [h.act_id, h.what, outcome].filter(Boolean).join(' ');
  const who = h.actor_id ? nameOf(names, `${h.actor_kind}:${h.actor_id}`) : h.actor_kind;
  return `${head}${h.pin ? ` ${pin(h.pin)}` : ''} · ${who}${h.note ? `: ${h.note}` : ''}`;
}

/** The merge reviews after an implement that name no pull request yet: what its finish carries its PR to (sunna#141). */
export function prReviewsAfter<T extends Reviewish & { act_id: string }>(layers: T[][], id: string): string[] {
  const at = layers.findIndex((l) => l.some((a) => a.act_id === id));
  if (at < 0) return [];
  return layers
    .slice(at + 1)
    .flat()
    .filter(wantsPr)
    .map((a) => a.act_id);
}

/**
 * Where a refusal of a review can send the work (sunna#142): the
 * activities in the layers before it, and the default, its throwback, or
 * else the nearest earlier activity that is not itself a review. An
 * empty list is a refusal the server would refuse: the screen does not
 * send it.
 */
export function returnTargets<T extends { act_id: string; type: string }>(
  layers: T[][],
  id: string,
  throwback: string | null,
  returns: { targets: { act: string; hold: unknown }[]; initial: string | null } | null = null,
): { choices: T[]; initial: string | null } {
  const at = layers.findIndex((l) => l.some((a) => a.act_id === id));
  const earlier = at < 0 ? [] : layers.slice(0, at).flat();
  // The server's read of each return, by the decide route's own check
  // (sunna/queue#32): only the ones it would take are offered, and its
  // first choice is preselected.
  if (returns) {
    const taken = new Set(returns.targets.filter((t) => t.hold === null).map((t) => t.act));
    return { choices: earlier.filter((a) => taken.has(a.act_id)), initial: returns.initial };
  }
  const choices = earlier;
  if (throwback && choices.some((a) => a.act_id === throwback)) return { choices, initial: throwback };
  const nearest = [...choices].reverse().find((a) => a.type !== 'review') ?? choices[choices.length - 1];
  return { choices, initial: nearest?.act_id ?? null };
}

// ---- Questions as their own object (sunna#197) ----

/** A task's layers with no question row in them: a question is no activity (sunna#197), so one from an older server is never drawn as a step. */
export function workLayers<A extends { type: string }>(layers: A[][]): A[][] {
  return layers.map((l) => l.filter((a) => a.type !== 'question'));
}

/** The questions attached to a step (sunna#197), in the order asked. */
export function questionsBeside(questions: QueueQuestion[], actId: string): QueueQuestion[] {
  return questions.filter((q) => q.asks === actId);
}

/** A step's own open questions: while any is, its finish, skip, promote and review decisions wait (sunna#197). */
export function openQuestionsOn(questions: QueueQuestion[], actId: string): QueueQuestion[] {
  return questions.filter((q) => q.asks === actId && q.status === 'open');
}

/** A question by its citation, or by an old question activity's id it keeps as an alias. */
export function questionBy(questions: QueueQuestion[], id: string): QueueQuestion | undefined {
  return questions.find((q) => q.citation === id) ?? questions.find((q) => q.alias === id);
}

/** Whether an id reads as a question's citation (`50.8/q1`): the grammar's exact question ref, never a pattern of its own (client#38, apsu#70). */
export const isQuestionCitation = (id: string) => exactRef('question', id);

/** A question's decision, or that a migrated one recorded none: never written in. */
export const decisionWords = (q: Pick<QueueQuestion, 'decision'>) => q.decision ?? 'decision not recorded';

/** Who asked a question, or that a migrated one recorded nobody. */
export const askerWords = (q: Pick<QueueQuestion, 'asker'>, names: Names) => (q.asker ? nameOf(names, q.asker) : 'not recorded');

/** A question's lean, or "not recorded" for a migrated one that never had one (sunna#197): never written in. */
export const leanWords = (q: Pick<QueueQuestion, 'lean' | 'lean_recorded'>) => (q.lean_recorded && q.lean ? q.lean : 'not recorded');

/** A question's status in words: open with its answerer, answered, withdrawn with its note, or superseded by its successor. */
export function questionState(q: QueueQuestion, names: Names): string {
  switch (q.status) {
    case 'open':
      return `open, with ${nameOf(names, q.answerer)}`;
    case 'answered':
      return `answered: ${q.answer ?? ''}`;
    case 'withdrawn':
      return `withdrawn${q.note ? `: ${q.note}` : ''}`;
    case 'superseded':
      return `superseded${q.superseded_by ? ` by ${q.superseded_by}` : ''}`;
  }
}

/** A question in words, by its citation: to whom, the decision, whether it was passed on (sunna#178), and where it stands. */
export function questionLine(q: QueueQuestion, names: Names): string {
  const routed = q.routed ? ` — passed on by ${nameOf(names, q.routed.from)}: ${q.routed.note ?? ''}` : '';
  return `${q.citation} to ${nameOf(names, q.answerer)}: ${decisionWords(q)}${routed} — ${questionState(q, names)}`;
}

/** What a step's own open questions hold (sunna#197), naming each by citation and the three ways it ends; null with none open. */
export function heldByQuestions(open: QueueQuestion[], names: Names): string | null {
  if (open.length === 0) return null;
  const each = open.map((q) => `${q.citation} (${nameOf(names, q.answerer)} answers it)`).join(', ');
  return `Its close waits on ${each}: Finish, Skip, Promote and its decisions wait until ${open.length === 1 ? 'it is' : 'each is'} answered, or withdrawn or superseded by its asker, the task's owner or a witness.`;
}

/** Whether the viewer may withdraw or supersede a question (sunna#197): its asker (her coder's counting as hers), the task's owner or a witness. */
export function mayCloseQuestion(q: Pick<QueueQuestion, 'asker'>, owner: string, me: string): boolean {
  const hers = me.startsWith('resident:') ? `coder:${me.slice('resident:'.length)}` : null;
  return me.startsWith('witness:') || me === owner || (q.asker !== null && (me === q.asker || hers === q.asker));
}

/** The statuses Work's Questions filters by (sunna#197): never skipped. */
export const QUESTION_STATUSES: QueueQuestionStatus[] = ['open', 'answered', 'withdrawn', 'superseded'];

/** Oldest asked first (client#34): the longest a question has waited leads. */
export const oldestFirst = <Q extends Pick<QueueQuestion, 'asked_at'>>(qs: Q[]) => [...qs].sort((a, b) => (Date.parse(a.asked_at ?? '') || 0) - (Date.parse(b.asked_at ?? '') || 0));

/** How long a question has been open, from the list read's seconds, else from when it was asked. */
export function openFor(q: Pick<QueueQuestionListed, 'open_for' | 'asked_at'>, now = Date.now()): string {
  return q.open_for != null ? since(new Date(now - q.open_for * 1000).toISOString(), now) : since(q.asked_at, now);
}

/**
 * A task's questions by their asking step (sunna#197): each step of the
 * layers that has any, in layer order, then each removed step's, marked
 * removed and kept under its id.
 */
export function questionsByStep(layers: { act_id: string }[][], questions: QueueQuestion[]): { step: string; removed: boolean; questions: QueueQuestion[] }[] {
  const steps = layers.flat().map((a) => a.act_id);
  const groups = steps.map((step) => ({ step, removed: false, questions: questionsBeside(questions, step) })).filter((g) => g.questions.length > 0);
  const gone = [...new Set(questions.filter((q) => !steps.includes(q.asks)).map((q) => q.asks))];
  return [...groups, ...gone.map((step) => ({ step, removed: true, questions: questionsBeside(questions, step) }))];
}

/** A history row belongs to a question when it names it: by its citation or alias as its id, or on its asking step naming its citation. */
export function historyOfQuestion<H extends { act_id: string | null; what: string; note: string | null }>(rows: H[], q: QueueQuestion): H[] {
  // On its asking step the server writes `<citation> asked`, `… answered`, `… withdrawn`, `… routed to <witness>`, `… superseded by …`.
  const names = (what: string) => what === q.citation || what.startsWith(`${q.citation} `);
  return rows.filter((h) => h.act_id === q.citation || (q.alias !== null && h.act_id === q.alias) || (h.act_id === q.asks && names(h.what)));
}

/**
 * Who a new question goes to first (sunna#178): the asking step's
 * holder's resident (her coder counting as her), else the task's
 * owner when a resident; '' when neither is a resident of the house.
 */
export function preferredAnswerer(holder: string, owner: string, members: { assignee: string; kind: string }[]): string {
  const residents = new Set(members.filter((m) => m.kind === 'resident').map((m) => m.assignee));
  const hers = holder.startsWith('coder:') ? `resident:${holder.slice('coder:'.length)}` : holder;
  if (residents.has(hers)) return hers;
  if (residents.has(owner)) return owner;
  return '';
}

/**
 * Whether a question may be asked beside a step (sunna#157, #197), as the
 * server checks it: the step sits in the task's open layer, and
 * the asker holds it (her coder's counting as hers), owns the task
 * or is a witness.
 */
export function mayAsk(a: { type: string; layer: number; assignee: string }, task: { status: string; owner: string; open_layer: number | null }, me: string): boolean {
  if (task.status !== 'open' || a.type === 'question' || a.layer !== task.open_layer) return false;
  const hers = me.startsWith('resident:') ? `coder:${me.slice('resident:'.length)}` : null;
  return me.startsWith('witness:') || me === task.owner || me === a.assignee || hers === a.assignee;
}

/** A task's lineage in words (sunna#152, #156): its frozen proposal, its successor documents, where it was found. */
export function lineageLines(page: {
  frozen?: { act: string; artifact: string | null; pin: string } | null;
  successors?: { act: string; note: string | null; pr: string | null } | null;
  task: { source_task?: number | null; source_act?: string | null };
}): string[] {
  const lines: string[] = [];
  if (page.frozen) lines.push(`Frozen proposal: ${page.frozen.artifact ?? 'its document'} at ${page.frozen.pin.slice(0, 12)}, approved by ${page.frozen.act}.`);
  if (page.successors) lines.push(`Successor documents (${page.successors.act}${page.successors.pr ? `, ${page.successors.pr}` : ''}): ${page.successors.note ?? 'its finish named none'}.`);
  if (page.task.source_task != null) lines.push(`Found while working on task #${page.task.source_task}${page.task.source_act ? `, ${page.task.source_act}` : ''}.`);
  return lines;
}

/** What a release's page says of it (sunna#161), or null. */
export function stepWords(a: { type: string; awaiting_release?: boolean }): string | null {
  if (a.type === 'release')
    return a.awaiting_release
      ? 'Waits on the release: it is done by the platform once main contains the commit that merged its pull request into staging (a squashed release never does). Skip it with a note; it is never finished by hand.'
      : 'Once the PR review settles on the merge into staging, this waits on the release into main, and the platform settles it.';
  return null;
}

type Shaped = { layers: { name?: string | null; type: string; artifact?: string | null; destination?: string | null; action?: string | null; optional?: boolean; throwback?: string | null }[][] };

/**
 * Whether a house template's layers differ from its starter's: each
 * activity's name, type, slot, destination, action, optional flag and
 * throwback, layer by layer. Holders are left out, since a house may
 * name its members where the starter names roles (sunna#93, #150).
 */
export function differsFromStarter(house: Shaped, starter: Shaped): boolean {
  const shape = (t: Shaped) =>
    JSON.stringify(t.layers.map((l) => l.map((s) => [s.name ?? '', s.type, s.artifact ?? null, s.destination ?? null, s.action ?? null, s.optional === true, s.throwback ?? null])));
  return shape(house) !== shape(starter);
}

// ---- Work's tabs (client#34)

/** Which task a thread is under, and its kind, from the list or its path (`threads/work-task-<n>`). */
export function threadOf(path: string, data?: WorkThreads): { task: number | null; kind: 'task' | 'work_doc'; title: string } {
  for (const t of data?.tasks ?? []) {
    if (t.thread.path === path) return { task: t.number, kind: 'task', title: `#${t.number} · ${t.title}` };
    const d = t.doc_threads.find((x) => x.path === path);
    if (d) return { task: t.number, kind: 'work_doc', title: `#${t.number} · ${d.doc ?? d.title}` };
  }
  const m = /^threads\/work-task-(\d+)$/.exec(path);
  return m ? { task: Number(m[1]), kind: 'task', title: `Task #${m[1]}` } : { task: null, kind: 'work_doc', title: path };
}

// ---- Resolve conflicts, the merge pass and the reset buttons (task #56: sunna#198 to #207) ----

/** A return's, refusal's or re-run's reason in words (sunna#201, #204). */
export const MERGE_REASONS: Record<QueueMergeFact['reason'], string> = {
  conflict: 'a conflict',
  failing_checks: 'failing checks',
  behind_staging: 'behind staging',
  head_mismatch: 'head mismatch',
  checks_not_green: 'checks not green yet',
  blocked: 'blocked',
  mergeability_pending: 'mergeability not computed yet',
  mergeability_unresolved: 'mergeability unresolved',
  rerun: 'failed checks re-run',
};

const short = (sha: string | null) => (sha ? sha.slice(0, 7) : null);

/** A fact's heading (sunna#204): a return names its reason, a refusal that nothing merged, a re-run its reason, a lapse that the approvals lapsed (sunna#200). */
export function factHeading(f: Pick<QueueMergeFact, 'kind' | 'reason' | 'pr'>): string {
  const pr = f.pr ?? 'Its pull request';
  const reason = MERGE_REASONS[f.reason] ?? f.reason;
  switch (f.kind) {
    case 'rerun':
      return `${pr}: ${reason}`;
    case 'lapsed':
      return `${pr}: approvals lapsed`;
    case 'return':
      return `${pr} returned: ${reason}`;
    default:
      return `${pr} not merged: ${reason}`;
  }
}

/**
 * A fact's particulars, one line each (sunna#201, #204): the head that
 * lost approval and the base it was approved on, the base it failed
 * against, the pull request that merged ahead, the new head awaiting
 * review once there is one, and the bounce count. A re-run has none: the
 * server's words name its head and that it is the head's one re-run.
 */
export function factLines(f: QueueMergeFact): string[] {
  if (f.kind === 'rerun') return [];
  const lines: string[] = [];
  if (f.kind === 'lapsed' && f.head) lines.push(`Moved to ${short(f.head)}${f.approved_head ? ` from ${short(f.approved_head)}` : ''}: the reviews open again.`);
  if (f.kind === 'return' && f.head) lines.push(`Lost approval: ${short(f.head)}${f.approved_base ? `, approved on ${short(f.approved_base)}` : ''}.`);
  if (f.kind === 'refusal' && f.head) lines.push(`Head read: ${short(f.head)}${f.approved_head && f.approved_head !== f.head ? `; approved: ${short(f.approved_head)}` : ''}${f.approved_base ? `, approved on ${short(f.approved_base)}` : ''}.`);
  if (f.failed_base) lines.push(`Failed against ${short(f.failed_base)}.`);
  if (f.ahead) lines.push(`Merged ahead of it: ${f.ahead}.`);
  if (f.kind === 'return') lines.push(f.new_head ? `New head awaiting review: ${short(f.new_head)}${f.new_base ? ` on ${short(f.new_base)}` : ''}.` : 'No new head yet.');
  if (f.bounces != null) lines.push(`Bounce count: ${f.bounces}.`);
  if (f.escalated) lines.push('This return escalated it to the witness instead of reopening resolve-conflicts.');
  return lines;
}

/** Whether a review shows the resolution range-diff as its main evidence (sunna#202): an as-built or PR review on the pr slot, after resolve-conflicts. */
export function showsRangeDiff(layers: { act_id: string; type: string; slot: string | null }[][], a: { act_id: string; type: string; slot: string | null }): boolean {
  if (a.type !== 'review' || a.slot !== 'pr') return false;
  const resolve = layers.findIndex((l) => l.some((x) => x.type === 'resolve-conflicts'));
  const at = layers.findIndex((l) => l.some((x) => x.act_id === a.act_id));
  return resolve >= 0 && at > resolve;
}

/** The reset that removed an activity id (sunna#205, #206), newest first, and how: cancelled (a taken step) or replaced; null when none did. A question it withdrew is a question, on its own page (sunna#197). */
export function removedBy(resets: QueueReset[], actId: string): { reset: QueueReset; how: 'cancelled' | 'replaced'; whose: string | null } | null {
  for (const reset of [...resets].reverse()) {
    const cancelled = reset.cancelled.find((c) => c.act_id === actId);
    if (cancelled) return { reset, how: 'cancelled', whose: cancelled.holder };
    if (reset.removed.includes(actId)) return { reset, how: 'replaced', whose: null };
  }
  return null;
}

/** A reset in a line: which, when, by whom, the template version before and after, and its reason (sunna#205, #206). */
export function resetLine(r: QueueResetSeen, names: Names): string {
  const which = r.kind === 'template' ? 'Template reset' : 'Document reset';
  const who = r.actor_id ? nameOf(names, `${r.actor_kind}:${r.actor_id}`) : (r.actor_kind ?? 'the platform');
  // A reset onto another template (sunna#205, amended) names both: the one before (or none) and the one after.
  const moved = r.template_before !== undefined && r.template_before !== r.template;
  const version = moved
    ? ` · ${r.template_before ? `${r.template_before} version ${r.version_before ?? '?'}` : 'no template'} → ${r.template ?? 'no template'} version ${r.version_after ?? '?'}`
    : r.template
      ? ` · ${r.template} version ${r.version_before ?? '?'} → ${r.version_after ?? '?'}`
      : '';
  return `${which} by ${who}, ${r.at.slice(0, 10)}${version}${r.reason ? ` · reason: ${r.reason}` : ''}`;
}

/** The note line's id: the Filters group and the Label and Status controls point to it (screen:next-house). */
export const BACKLOG_NOTE = 'backlog-note';
/** The one reason line every disabled arranging control points to. */
export const REORDER_REASON = 'backlog-reorder-reason';
export const REORDER_WORDS = 'Clear filters to reorder: the order is stored for the whole backlog.';
/** The backlog's saving line, which every arranging control points to while it is off. */
export const SAVING = 'backlog-saving';
/** A move that came while an arrangement was still saving: refused out loud, never dropped. */
export const UNSENT_WORDS = 'That change was not sent: the backlog was still saving. Make it again.';


/**
 * The note line: under Label or Status the count, "n of m open tasks
 * shown" (m under the same Whose and Project), or with nothing matching a
 * sentence naming the filters; under Whose or Project alone the narrowed
 * order; otherwise the whole backlog's words.
 */
export function noteWords({ narrowed, stepFiltered, arranger, person, project, labels, status, n, m, outside = 0 }: { narrowed: boolean; stepFiltered: boolean; arranger: boolean; person: string | null; project: string; labels: string[]; status: string | null; n: number; m: number; outside?: number }): string {
  if (stepFiltered) {
    // Waiting on input also lists what the backlog does not hold, apart below (outsideBacklog).
    const apart = outside > 0 ? `${outside} outside the backlog listed below` : '';
    if (n > 0) return `${n} of ${m} open tasks shown${apart ? `; ${apart}` : ''}`;
    const whose = person === null ? '' : person === 'you' ? ' of yours' : ` of ${person}'s`;
    const what = [...(labels.length ? [`labelled ${labels.join(' and ')}`] : []), ...(status !== null ? [statusWords(status)] : [])];
    return `No open task${outside > 0 ? ' in the backlog' : ''}${whose}${project ? ` in ${project}` : ''} is ${what.join(' and ')}${apart ? `; ${apart}` : ''}.`;
  }
  if (narrowed) return `The house's order${person ? `, narrowed to ${person === 'you' ? 'your' : `${person}'s`} tasks` : ''}${project ? ' in one project' : ''}. Ranks are the whole backlog's.`;
  return `The house's work in priority order. Lines work only what is open; the first entry with live work is always open.${arranger ? ' Drag a row by its handle, or use its ⋯ menu.' : ''}`;
}

// ---- Task #197: a review bound to its activity (client#41, #58) ----

/** Two spellings of one commit: one a prefix of the other, neither empty. */
export const sameCommit = (a: string | null | undefined, b: string | null | undefined) => !!a && !!b && (a.startsWith(b) || b.startsWith(a));

/** What an entry opens, in words (client#58): its pull request, the document, or nothing attached. */
export function reviewTarget(e: Pick<ReviewEntry, 'artifact' | 'slot'>): string {
  const pr = e.artifact?.match(/:pr\/(\d+)/);
  if (pr) return `PR #${pr[1]}`;
  if (e.artifact) return 'the document';
  return e.slot ? `nothing attached to ${e.slot}` : 'nothing attached';
}

/** An entry's line and its accessible name (client#58): `197.4 · the document @ abc1234`, `Review 197.4: the document at abc1234`. */
export function reviewWords(e: Pick<ReviewEntry, 'act' | 'artifact' | 'slot' | 'revision'>): { label: string; name: string } {
  const target = reviewTarget(e);
  const sha = e.revision ? e.revision.slice(0, 7) : null;
  return { label: `${e.act} · ${target}${sha ? ` @ ${sha}` : ''}`, name: `Review ${e.act}: ${target}${sha ? ` at ${sha}` : ''}` };
}

/** A line diff by longest common subsequence: each line kept, removed or added, in order. */
export function lineDiff(a: string[], b: string[]): { kind: 'same' | 'removed' | 'added'; text: string }[] {
  const n = a.length;
  const m = b.length;
  const lcs: number[][] = Array.from({ length: n + 1 }, () => new Array<number>(m + 1).fill(0));
  for (let i = n - 1; i >= 0; i--) for (let j = m - 1; j >= 0; j--) lcs[i][j] = a[i] === b[j] ? lcs[i + 1][j + 1] + 1 : Math.max(lcs[i + 1][j], lcs[i][j + 1]);
  const out: { kind: 'same' | 'removed' | 'added'; text: string }[] = [];
  let i = 0;
  let j = 0;
  while (i < n && j < m) {
    if (a[i] === b[j]) {
      out.push({ kind: 'same', text: a[i] });
      i++;
      j++;
    }
    else if (lcs[i + 1][j] >= lcs[i][j + 1]) out.push({ kind: 'removed', text: a[i++] });
    else out.push({ kind: 'added', text: b[j++] });
  }
  while (i < n) out.push({ kind: 'removed', text: a[i++] });
  while (j < m) out.push({ kind: 'added', text: b[j++] });
  return out;
}

