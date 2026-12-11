// The settings pages' logic, apart from their components (screens/next-settings.md).
import { RequestFailed } from '../../api/client';
import type { BudgetLine, KindEntry, ProfileEntry, QueueOverview, RegressionCard, RegressionRun, RegressionRunDetail, RouteEntry, RoutesData, WorkLine, WorkLineParallel, WorkQueue } from '../../api/types';
import { liveRuns, runLine } from '../house/queueText';
import { sortCards } from './deck';

/** What a refusal says: the server's meaning and remedy when it sent them, else the plain fact. */
export function saidOf(e: unknown): string {
  if (e instanceof RequestFailed && e.error) return [e.error.meaning, e.error.remedy].filter(Boolean).join(' ');
  return e instanceof Error ? e.message : 'That did not go through.';
}

/** A settings page's query key, `['resident', id, 'settings', area]`: kept where the pages import it, and built in `./keys`. */
export { settingsKey } from './keys';

export const day = (iso: string | null | undefined) => (iso ? iso.slice(0, 10) : '');
export const plural = (n: number, word: string) => `${n} ${word}${n === 1 ? '' : 's'}`;

/** A line's cap in words; "no limit" is a line that has none (nisaba#11). */
export function capLine(line: Pick<BudgetLine, 'cap' | 'period' | 'spent' | 'exceeded'>): string {
  const cap = line.cap === null ? 'no limit' : `$${line.cap} a ${line.period}`;
  return `$${line.spent} of ${cap}${line.exceeded ? ', stopped' : ''}`;
}

export const NAME = /^[a-z][a-z0-9-]{1,39}$/;

export function kindLine(k: KindEntry, name: string): string {
  const where = k.folder ? `${k.folder}/` : 'at the root';
  const gate = k.approvable ? 'waits on you at review' : 'no gate';
  const whose = k.own ? ` · ${name}'s, defined by ${k.created_by === 'witness' ? 'you' : name}` : '';
  return `${where} · ${gate}${whose}`;
}

export function routeLine(r: RouteEntry): string {
  const dir = r.direction === 'source' ? `in, as ${r.kind}` : `out, from ${r.kind}, at your approval`;
  return `${dir} · through ${r.profile} · ${r.cadence.replace('_', ' ')}`;
}

/** Whether a route of hers can be defined as drafted: a free name, a prompt, a standing profile and a landing kind. */
export function routeOk(data: RoutesData, d: { key: string; prompt: string; profile: string; kind: string }): boolean {
  return (
    NAME.test(d.key) &&
    !data.routes.some((r) => r.built_in && r.key === d.key) &&
    d.prompt.trim() !== '' &&
    d.prompt.length <= 4000 &&
    data.profiles.some((p) => p.key === d.profile && !p.revoked) &&
    data.landing.includes(d.kind)
  );
}

export const ADAPTER = /^[a-z0-9][a-z0-9_-]{0,31}$/;
export const ORIGIN = /^https:\/\/[a-z0-9.-]+(:[0-9]{1,5})?$/;

/** One entry a line, blanks and surrounding space dropped. */
export const lines = (text: string) =>
  text
    .split('\n')
    .map((l) => l.trim())
    .filter((l) => l !== '');

export function profileLine(p: ProfileEntry): string {
  const where = p.origin ?? 'signed in nowhere';
  const who = p.signed_in_as ? ` · signed in as ${p.signed_in_as}` : '';
  const reach = p.connector ? ` · through the ${p.connector} connector` : p.sites.length > 0 ? ` · reaches ${p.sites.join(', ')}` : '';
  return `${where}${who}${reach}`;
}

/** The account's answer to the notifications question, in words (gaia#25). */
/**
 * A subscription's label by the origin it was turned on from (gaia#68):
 * the origin's host, or that it was not recorded (one made before
 * origins were).
 */
export function originLabel(origin: string | null | undefined): string {
  if (!origin) return 'origin not recorded';
  try {
    return new URL(origin).host;
  } catch {
    return origin;
  }
}

/**
 * Whether a subscription is this device (gaia#68): exactly when its
 * endpoint equals the one this browser's own service worker holds. A
 * browser holding none is no row; the origin is never a device's
 * identity, so a second browser on the same origin, and this browser's
 * subscription on another origin, never match.
 */
export const isThisDevice = (endpoint: string, mine: string | null | undefined): boolean => !!mine && endpoint === mine;

export function answerLine(answered: 'subscribed' | 'declined' | null | undefined, at: string | null | undefined): string {
  const when = at ? ` on ${new Date(at).toLocaleDateString()}` : '';
  if (answered === 'subscribed') return `You said yes${when}.`;
  if (answered === 'declined') return `You said no thanks${when}; no device asks again. You can still turn them on here.`;
  return 'Not answered yet: the bell asks until you do.';
}

export const trialCount = (run: RegressionRun) => run.tests.length + (run.behaviours?.length ?? 0) + (run.commitments?.length ?? 0);

/** A card pushed live joins the deck where a reload would put it, once. */
export function withCard(d: RegressionRunDetail | undefined, ref: string, card: RegressionCard): RegressionRunDetail | undefined {
  if (!d || d.run.ref !== ref || d.cards.some((c) => c.card_ref === card.card_ref)) return d;
  return {
    ...d,
    cards: sortCards([...d.cards, card]),
    run: { ...d.run, cards: d.run.cards + 1 },
  };
}

/** The arguments as written, laid out when they are the JSON object a call should carry. */
export function argumentsText(raw: string): string {
  try {
    const parsed: unknown = JSON.parse(raw);
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
      return Object.keys(parsed).length === 0 ? 'with nothing' : JSON.stringify(parsed, null, 2);
    }
  } catch {
    // Not JSON: shown as written.
  }
  return raw.trim() === '' || raw.trim() === 'null' ? 'with nothing' : raw;
}

export const dollars = (nano: number) => `$${(nano / 1e9).toFixed(2)}`;

/** A span in the largest two units that say it: "45m", "2h 10m", "3d 4h"; under a minute is "under a minute". */
export function span(seconds: number): string {
  const m = Math.floor(seconds / 60);
  if (m < 1) return 'under a minute';
  if (m < 60) return `${m}m`;
  const h = Math.floor(m / 60);
  if (h < 24) return m % 60 ? `${h}h ${m % 60}m` : `${h}h`;
  return h % 24 ? `${Math.floor(h / 24)}d ${h % 24}h` : `${Math.floor(h / 24)}d`;
}

// A run past this is marked for a look (sunna#58): a guess, not a
// measure; the loop itself ends a run only once it is stale (sunna#37).
export const LONG_RUN_SECONDS = 60 * 60;

/** The running activity's run so far, in seconds, or null when nothing runs. */
export function runSeconds(q: Pick<WorkQueue, 'running_act' | 'running_since'>, nowMs: number): number | null {
  if (!q.running_act || !q.running_since) return null;
  return Math.max(0, Math.floor((nowMs - Date.parse(q.running_since)) / 1000));
}

/**
 * The line in one line (sunna#86): the house queue activity it runs and
 * for how long, or why it rests; the day's runs and the work budget. The
 * old queue's items and its arming are retired (sunna#102). With task
 * 27's `runs` (sunna#169), each live run apart by its title, paused ones
 * marked so; from an older server, its one `running_*` run as before.
 * An overrun past the cap is said when there is one (sunna#166).
 */
export function loopLine(name: string, q: WorkLine, nowMs: number = Date.now()): string {
  const cap = q.budget ? `${dollars(q.budget.left)} left of ${dollars(q.budget.cap)} a ${q.budget.period}` : 'no cap';
  const over = overrunLine(q);
  const runs = `${q.runs_today} of ${q.runs_a_day} runs today; work budget: ${cap}.${over ? ` ${over}` : ''}`;
  const live = liveRuns(q);
  if (Array.isArray(q.runs) && live.length > 0) return `${live.length === 1 ? 'Running' : `Running ${plural(live.length, 'run')}`}: ${live.map((r) => runLine(r, nowMs)).join('; ')}. ${runs}`;
  if (q.running_act) {
    const run = runSeconds(q, nowMs);
    return `Running activity ${q.running_act} of task #${q.running_task}${run === null ? '' : `, for ${span(run)}`}. ${runs}`;
  }
  if (q.rested) return `Resting: ${q.rested}. ${runs}`;
  return `${name}'s line has not run yet. ${runs}`;
}

/** The work line's overrun past its cap (sunna#166), as recorded, or null when there is none (or an older server sends none). */
export function overrunLine(q: Pick<WorkLine, 'money'>): string | null {
  const over = q.money?.overrun_nanos ?? 0;
  return over > 0 ? `Overrun past the cap: ${dollars(over)}.` : null;
}

/**
 * How many runs her line may hold at once (sunna#162), in words: her N,
 * the ceiling in force (her household's M when its witness set it, else
 * the platform's default, sunna#179; an older server's is the
 * platform's), and her household's M beside it, or that none is set, with
 * what the household runs now.
 */
export function parallelLine(p: WorkLineParallel): string {
  const limits = p.m === null ? `the platform's default is ${p.ceiling}; no household limit set` : `the household's limit is ${p.m}, across all its residents`;
  return `Up to ${plural(p.n, 'run')} at once (${limits}); ${p.household_live} live across the household now.`;
}

/** The household's M and its bounds (sunna#162, #179), as the house queue's overview gives them. */
export type HouseholdParallel = NonNullable<QueueOverview['parallel']>;

/** The least the household's M may be (sunna#179): the platform's default, and one place for each resident. */
export const householdRunsFloor = (p: HouseholdParallel) => Math.max(p.platform_ceiling, p.residents);

/** The household's M in words (sunna#179): set, or unset with each line on its own, and what runs now. */
export function householdRunsLine(p: HouseholdParallel): string {
  const live = `${p.household_live} live now`;
  return p.m === null
    ? `Runs at once across the house: not set, so each resident's line runs on its own, up to the platform's default of ${p.platform_ceiling}; ${live}.`
    : `Runs at once across the house: ${p.m}, the most live across all its residents and each one's ceiling; ${live}.`;
}

/** Whether a drafted N may be sent: a whole number from 1. The ceiling and M are the server's to refuse, naming them. */
export const parallelOk = (draft: string) => /^[1-9][0-9]*$/.test(draft.trim());

/** Whether a drafted M may be sent: a whole number from its floor to the platform's bound (sunna#179). The server refuses the rest, naming the bound. */
export const householdRunsOk = (draft: string, p: HouseholdParallel) => parallelOk(draft) && Number(draft) >= householdRunsFloor(p) && Number(draft) <= p.house_max;

/**
 * The one command that sets a resident up on a Mac or under WSL2
 * (dioscuri#8, dioscuri#13): the same for any resident, either setup and
 * either machine, her slug and id in it and
 * never a token, which the script asks for. Single-quoted where a value
 * came from a person, so a shell reads it as written.
 */
export function setupCommand(origin: string, kind: 'writer' | 'coder' | 'reader' | 'runner', slug: string, residentId: string, extra: { substack?: string; email?: string } = {}): string {
  const q = (v: string) => `'${v.replace(/'/g, `'\\''`)}'`;
  const parts = [`bash <(curl -fsSL ${origin.replace(/\/$/, '')}/setup.sh)`, kind, '--slug', slug, '--resident', residentId];
  if (kind === 'reader' && extra.substack?.trim()) parts.push('--substack', q(extra.substack.trim()));
  if (kind === 'reader' && extra.email?.trim()) parts.push('--email', q(extra.email.trim()));
  return parts.join(' ');
}
