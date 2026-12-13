import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useState, type ReactNode } from 'react';
import { api, RequestFailed } from '../../api/client';
import type { ApiError } from '../../api/types';
import { CopyButton } from '../CopyButton';
import { resetWords, runtimeName } from '../shell/CoderNotice';
import { useSubject } from '../state/resident';
import { Card, Field, Said, Select } from './common';
import { day, plural, settingsKey, setupCommand } from './logic';
import * as css from './settings.css';
import { useAct } from './useAct';

// The things a resident has on the witness's computer, a Mac or WSL2 on
// Windows (dioscuri#8, dioscuri#13; the witness, 2026-11-16: "setting up
// one resident vs setting up two would ideally have identical steps"):
// each is one token and one command, the same for every resident and on
// either machine. Her coder (dioscuri#15, dioscuri#16, sunna#218) is the
// writing room's twin with the shell and files, one setup per runtime,
// each registering `coder-<runtime>` as brain; the old `coding-agent`
// adapter stands for Claude Code's until it is renamed.
const SETUPS = [
  {
    kind: 'writer' as const,
    adapter: 'writing-room',
    role: 'brain',
    title: 'Writing room',
    button: 'the writing room',
    words: (n: string) => `Claude Code with ${n}'s memory, for writing and research as she goes. Nothing in it can answer people, post or change who she is.`,
  },
  {
    kind: 'reader' as const,
    adapter: 'scrape',
    role: 'reader',
    title: 'Reader',
    button: 'the reader',
    words: (n: string) => `Reads ${n}'s mail and Substack, researches and fetches for her, and sends the replies you approve. It never speaks as her.`,
  },
  {
    kind: 'runner' as const,
    adapter: 'runner',
    role: 'runner',
    title: 'Runner',
    button: 'the runner',
    words: (n: string) =>
      `Runs ${n}'s turns on this computer through your own Claude subscription, with her tools and nothing else. Her turns go to it once you choose the runner under "Where her turns run".`,
  },
];

/** The runtimes her coder can run on (contract §2.1), Claude Code first. */
export const CODER_RUNTIMES = ['claude-code', 'codex'] as const;
type CoderRuntime = (typeof CODER_RUNTIMES)[number];

const CODER_WORDS: Record<CoderRuntime, (n: string) => string> = {
  'claude-code': (n) =>
    `Claude Code with ${n}'s memory and the shell and files of its own folder, where her coder does the code steps the queue hands it. Claude Code asks you before each command or edit, as it always does.`,
  codex: (n) => `Codex with ${n}'s memory in the same folder, as her coder's primary or as the secondary her primary hands runs to. Codex asks you before each command or edit through its own approvals.`,
};

const CODER_LAST: Record<CoderRuntime, string> = {
  'claude-code': 'sign in to Claude once in its own configuration, clone the repositories it works on into its folder, then start it',
  codex: "sign in once in each of its two homes (its own and the worker's, with codex login), clone the repositories it works on into its folder, start it, then trust its hooks in Codex's /hooks in both homes: until you do, its conversations never reach Oneiroi",
};

type Kind = (typeof SETUPS)[number]['kind'] | `coder-${CoderRuntime}`;

// What each installer prints last, in words.
const LAST: Record<Kind, (name: string) => string> = {
  writer: () => 'sign in to Claude once, then start the room',
  'coder-claude-code': () => CODER_LAST['claude-code'],
  'coder-codex': () => CODER_LAST.codex,
  reader: (name) => `sign in to Substack as ${name} once, then load its two jobs`,
  runner: () => 'sign in to Claude once in its own configuration, with the subscription her turns will use, then load its job',
};

/** One thing to set up: its words, its token made here, and the one command. */
interface Setup {
  kind: Kind;
  adapter: string;
  role: string;
  title: string;
  button: string;
  words: (n: string) => string;
  /** The adapters that count as this one set up: an old name kept until it is renamed. */
  held?: string[];
  /** What the command adds after the slug and id. */
  flags?: string;
}

/** The adapters that stand for each runtime's coder: Claude Code's old `coding-agent` until the rename (contract §2.1). */
const CODER_HELD: Record<CoderRuntime, string[]> = { 'claude-code': ['coder-claude-code', 'coding-agent'], codex: ['coder-codex'] };

const coderSetup = (runtime: CoderRuntime, role: 'primary' | 'secondary'): Setup => ({
  kind: `coder-${runtime}`,
  adapter: `coder-${runtime}`,
  role: 'brain',
  title: runtimeName(runtime),
  button: runtimeName(runtime),
  words: CODER_WORDS[runtime],
  held: CODER_HELD[runtime],
  flags: `--runtime ${runtime} --role ${role}`,
});

/**
 * The resident's things on the witness's computer. The truss daemon's
 * card (truss#3) goes under her coder, in the `daemon` slot: Connections
 * passes `TrussDaemon` there.
 */
export function OnYourComputer({ daemon }: { daemon?: ReactNode }) {
  const { id, slug, name } = useSubject();
  const adapters = useQuery({ queryKey: settingsKey(id, 'adapters'), queryFn: () => api.adapters(id) });
  const [issued, setIssued] = useState<{ kind: Kind; token: string } | null>(null);
  const [substack, setSubstack] = useState('');
  const [email, setEmail] = useState('');
  const act = useAct();
  const origin = typeof window === 'undefined' ? '' : window.location.origin;
  const live = (names: string[]) => (adapters.data ?? []).find((x) => names.includes(x.adapter) && !x.revoked_at);
  const coders = useQuery({ queryKey: settingsKey(id, 'coders'), queryFn: () => codersApi.read(id), retry: false });
  // Which role a runtime's command names: the roles once read, otherwise registration order (the first coder set up is primary).
  const roleOf = (runtime: CoderRuntime): 'primary' | 'secondary' => {
    if (coders.data?.primary) return coders.data.primary === runtime ? 'primary' : 'secondary';
    const another = CODER_RUNTIMES.some((r) => r !== runtime && live(CODER_HELD[r]));
    return another && !live(CODER_HELD[runtime]) ? 'secondary' : 'primary';
  };

  const setup = (s: Setup) => {
    const held = live(s.held ?? [s.adapter]);
    const open = issued?.kind === s.kind;
    const base = setupCommand(origin, s.kind.startsWith('coder-') ? 'coder' : (s.kind as 'writer' | 'reader' | 'runner'), slug, id, { substack, email });
    const command = s.flags ? `${base} ${s.flags}` : base;
    return (
      <section key={s.kind} className={css.column} aria-label={s.title}>
        <h3 className={css.subheading}>{s.title}</h3>
        <p className={css.note}>{s.words(name)}</p>
        {held && !open && (
          <p className={css.note}>
            Set up since {day(held.registered_at)}
            {held.adapter !== s.adapter ? ` (as ${held.adapter}, which becomes ${s.adapter} with its token kept)` : ''}. Setting it up again replaces its token, and the old one stops at once.
          </p>
        )}
        {s.kind === 'reader' && (
          <>
            <Field label={`${name}'s Substack handle (optional)`} value={substack} onChange={(e) => setSubstack(e.target.value)} />
            <Field label={`${name}'s email address (optional)`} value={email} onChange={(e) => setEmail(e.target.value)} />
          </>
        )}
        {open ? (
          <>
            <p className={css.text}>1. Copy the token. It is shown this once; paste it only where the command asks.</p>
            <code aria-label={`${s.title} token`} className={css.token}>
              {issued.token}
            </code>
            <div className={css.row}>
              <CopyButton className={css.secondary} text={issued.token} label="Copy the token" />
            </div>
            <p className={css.text}>2. Run this in a terminal, and paste the token when it asks:</p>
            <code aria-label={`${s.title} command`} className={css.token}>
              {command}
            </code>
            <div className={css.row}>
              <CopyButton className={css.secondary} text={command} label="Copy the command" />
              <button type="button" className={css.quiet} onClick={() => setIssued(null)}>
                Done
              </button>
            </div>
            <p className={css.note}>3. Then do what the command prints last: {LAST[s.kind](name)}.</p>
          </>
        ) : (
          <div>
            <button
              type="button"
              className={held ? css.secondary : css.primary}
              disabled={act.busy || slug === ''}
              onClick={() =>
                void act.run(
                  () => api.registerAdapter(id, s.adapter, s.role).then((r) => setIssued({ kind: s.kind, token: r.token })),
                  settingsKey(id, 'adapters'),
                  settingsKey(id, 'coders'),
                )
              }
            >
              {held ? `Set up ${s.button} again` : `Set up ${s.button}`}
            </button>
          </div>
        )}
      </section>
    );
  };

  const [writer, ...rest] = SETUPS;
  return (
    <Card title="On your computer">
      <p className={css.note}>
        Each is set up the same way for any resident: make its token here, run the command in a terminal, and paste the token when it asks. Each resident gets her own,
        so two never share a token or wait on each other.
      </p>
      <p className={css.note}>The same command works on a Mac and in a WSL2 shell on Windows.</p>
      {setup(writer)}
      <section className={css.column} aria-label="Her coder">
        <h3 className={css.subheading}>Her coder</h3>
        <p className={css.note}>One setup per runtime, in the same folder; the queue hands her code steps to her primary, and her primary may hand runs to her secondary.</p>
        {CODER_RUNTIMES.map((r) => setup(coderSetup(r, roleOf(r))))}
        {coders.data && <CoderRoles coders={coders.data} />}
        {/* The truss daemon's card (`TrussDaemon`), passed in by Connections. */}
        {daemon}
      </section>
      {rest.map(setup)}
      <Said said={act.said} />
    </Card>
  );
}

// ---- Her coder's roles (sunna#218; contract §4.2)

/** A secondary held back by its own usage limit: since when, and its reset if one was given. */
export interface CoderLimit {
  runtime: string;
  reset: string | null;
  since: string;
  delegation_id: string;
}

/** `GET /v1/residents/:id/coders`: her coder's roles, which runtimes are attached, the limited and the runs going. */
export interface Coders {
  primary: string | null;
  secondaries: string[];
  fallback: boolean;
  cap: number;
  /** False while the roles are derived from registration order. */
  set: boolean;
  attached: string[];
  limited: CoderLimit[];
  running: number;
}

/** The whole record a save sends. */
export type CodersSet = Pick<Coders, 'primary' | 'secondaries' | 'fallback' | 'cap'>;

export const CAP_MIN = 1;
export const CAP_MAX = 16;

// The coders routes are not in the generated client; the same door as `api`'s, typed here from contract §4.2.
async function call<T>(method: string, path: string, body?: unknown): Promise<T> {
  const response = await fetch(path, {
    method,
    credentials: 'include',
    headers: body === undefined ? {} : { 'content-type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await response.text();
  let json: unknown = null;
  try {
    json = text ? (JSON.parse(text) as unknown) : null;
  } catch {
    if (response.ok) throw new RequestFailed(response.status, null);
  }
  if (!response.ok) throw new RequestFailed(response.status, (json as { error?: ApiError } | null)?.error ?? null);
  return json as T;
}

/** Her coder's three routes, the witness's: read, save the whole record, clear a secondary's limit. */
export const codersApi = {
  read: (residentId: string) => call<Coders>('GET', `/v1/residents/${residentId}/coders`),
  set: (residentId: string, set: CodersSet) => call<Coders>('PUT', `/v1/residents/${residentId}/coders`, set),
  clearLimit: (residentId: string, runtime: string) => call<Coders>('POST', `/v1/residents/${residentId}/coders/clear-limit`, { runtime }),
};

const listed = (runtimes: string[]) => (runtimes.length > 0 ? runtimes.map(runtimeName).join(', ') : 'none');

/** What a save or a clear leaves, in a line. */
export function codersSaid(c: Coders): string {
  const second = c.secondaries.length > 0 ? `${listed(c.secondaries)} secondary` : 'no secondary';
  return `${runtimeName(c.primary)} primary, ${second}; automatic fallback ${c.fallback ? 'on' : 'off'}; at most ${plural(c.cap, 'secondary run')} at once.`;
}

/**
 * Her coder's roles, the witness's alone (sunna#218): which runtime is
 * primary and which secondary (or none), the automatic fallback switch,
 * the cap on secondary runs at once, which runtimes are attached and how
 * many runs are going, and each limited secondary with Clear limit. A
 * refused read shows none of it.
 */
export function CoderRoles({ coders }: { coders: Coders }) {
  const { id } = useSubject();
  const queries = useQueryClient();
  const act = useAct();
  const [draft, setDraft] = useState<CodersSet>(() => draftOf(coders));
  const [seen, setSeen] = useState(coders);
  // A new read (another tab's save, a limit set or cleared) resets the draft to it.
  if (seen !== coders) {
    setSeen(coders);
    setDraft(draftOf(coders));
  }
  const primary = draft.primary ?? CODER_RUNTIMES[0];
  const others = CODER_RUNTIMES.filter((r) => r !== primary);
  const capOk = Number.isInteger(draft.cap) && draft.cap >= CAP_MIN && draft.cap <= CAP_MAX;
  const answered = (next: Coders) => {
    queries.setQueryData(settingsKey(id, 'coders'), next);
    return codersSaid(next);
  };

  return (
    <fieldset className={css.column} aria-label="Her coder's roles" disabled={act.busy}>
      <legend className={css.subheading}>Roles</legend>
      {!coders.set && <p className={css.note}>Until you set them, the roles follow registration order: the first coder set up is primary, the next secondary.</p>}
      <p className={css.text}>
        Attached: {listed(coders.attached)} · {coders.running === 0 ? 'no delegated runs going' : `${plural(coders.running, 'delegated run')} going`}
      </p>
      <Select
        label="Primary"
        value={primary}
        onChange={(v) => setDraft({ ...draft, primary: v, secondaries: draft.secondaries.filter((r) => r !== v) })}
      >
        {CODER_RUNTIMES.map((r) => (
          <option key={r} value={r}>
            {runtimeName(r)}
          </option>
        ))}
      </Select>
      <Select label="Secondary" value={draft.secondaries[0] ?? ''} onChange={(v) => setDraft({ ...draft, secondaries: v ? [v] : [] })}>
        {others.map((r) => (
          <option key={r} value={r}>
            {runtimeName(r)}
          </option>
        ))}
        <option value="">None</option>
      </Select>
      <label className={css.check}>
        <input type="checkbox" checked={draft.fallback} onChange={(e) => setDraft({ ...draft, fallback: e.target.checked })} /> Automatic fallback: when the secondary is limited, the primary does
        the run itself
      </label>
      <Field
        label={`Secondary runs at once (${CAP_MIN} to ${CAP_MAX}; a change applies to the next run)`}
        type="number"
        min={CAP_MIN}
        max={CAP_MAX}
        value={Number.isNaN(draft.cap) ? '' : String(draft.cap)}
        onChange={(e) => setDraft({ ...draft, cap: e.target.value === '' ? Number.NaN : Number(e.target.value) })}
      />
      {!capOk && <p className={css.refused}>The cap is a whole number from {CAP_MIN} to {CAP_MAX}.</p>}
      <div>
        <button type="button" className={css.primary} disabled={act.busy || !capOk} onClick={() => void act.run(() => codersApi.set(id, { ...draft, primary }).then(answered))}>
          Save the roles
        </button>
      </div>
      {coders.limited.map((l) => (
        <div key={l.runtime} className={css.row} aria-label={`${runtimeName(l.runtime)} limited`}>
          <p className={css.text}>
            {runtimeName(l.runtime)} is limited since {new Date(l.since).toLocaleString()}; {resetWords(l.reset)}.
          </p>
          <button type="button" className={css.secondary} disabled={act.busy} onClick={() => void act.run(() => codersApi.clearLimit(id, l.runtime).then(answered))}>
            Clear limit
          </button>
        </div>
      ))}
      <Said said={act.said} />
    </fieldset>
  );
}

const draftOf = (c: Coders): CodersSet => ({ primary: c.primary ?? CODER_RUNTIMES[0], secondaries: c.secondaries.slice(0, 1), fallback: c.fallback, cap: c.cap });
