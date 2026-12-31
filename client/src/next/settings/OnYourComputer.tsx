import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useState, type ReactNode } from 'react';
import { api } from '../../api/client';
import type { Coders, CodersSet } from '../../api/types';
import { CopyButton } from '../CopyButton';
import { resetWords, runtimeName } from '../shell/CoderNotice';
import { useSubject } from '../state/resident';
import { Card, Field, Said, Select } from './common';
import { CoderCaps, CoderSettingsCard } from './CoderSettings';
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
    words: (n: string) =>
      `Claude Code with ${n}'s memory, for writing and research as she goes. It can't post, answer the public or the household's threads, or edit her identity files or her agreement. It can still write letters to housemates and her coder, and keep notes in her own records.`,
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
    `Claude Code with ${n}'s memory and the shell and files of its own folder, where her coder does the code steps the queue hands it. It runs hands-off in Auto, and as her primary you reach it from your phone through Remote Control.`,
  codex: (n) =>
    `Codex with ${n}'s memory in the same folder, as her coder's primary or as the secondary her primary hands runs to. It runs hands-off in Auto, bounded by its sandbox.`,
};

// Setup's closing text in words (dioscuri#19): the phone path for each runtime, and the card for its settings.
const CODER_LAST: Record<CoderRuntime, (slug: string) => string> = {
  'claude-code': (slug) =>
    `sign in to Claude once in each of its two homes (its own and the worker's), clone the repositories it works on into its folder, then start it with oneiroi-claude-code ${slug}: it is held in tmux and runs with Remote Control on, so it is in the Claude app's session list on your phone. Its models are set on this card, read at each start`,
  codex: (slug) =>
    `sign in once in each of its two homes (its own and the worker's, with codex login), clone the repositories it works on into its folder, start it with oneiroi-codex ${slug}, which runs in that terminal with no tmux, then trust its hooks in Codex's /hooks in both homes: until you do, its conversations never reach Oneiroi. Your phone reaches it by her letters and the bell; its models and network are set on this card, read at each start`,
};

type Kind = (typeof SETUPS)[number]['kind'] | `coder-${CoderRuntime}`;

// What each installer prints last, in words.
const LAST: Record<Kind, (name: string, slug: string) => string> = {
  writer: () => 'sign in to Claude once, then start the room',
  'coder-claude-code': (_name, slug) => CODER_LAST['claude-code'](slug),
  'coder-codex': (_name, slug) => CODER_LAST.codex(slug),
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
  const coders = useQuery({ queryKey: settingsKey(id, 'coders'), queryFn: () => api.coders(id), retry: false });
  // Which role a runtime's command names: the roles once read, otherwise registration order (the first coder set up is primary).
  const roleOf = (runtime: CoderRuntime): 'primary' | 'secondary' => {
    if (coders.data?.primary) return coders.data.primary === runtime ? 'primary' : 'secondary';
    const another = CODER_RUNTIMES.some((r) => r !== runtime && live(CODER_HELD[r]));
    return another && !live(CODER_HELD[runtime]) ? 'secondary' : 'primary';
  };

  // The caps on the steps her coder holds (sunna#215), read only here; Work sets them.
  const work = useQuery({ queryKey: settingsKey(id, 'work'), queryFn: () => api.work(id), enabled: !!coders.data, retry: false });
  const coderSettings = (kind: Kind) => {
    const runtime = kind.startsWith('coder-') ? kind.slice('coder-'.length) : null;
    const settings = runtime ? (coders.data?.settings ?? []).find((x) => x.runtime === runtime) : undefined;
    return settings ? <CoderSettingsCard settings={settings} slug={slug} /> : null;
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
            <p className={css.note}>3. Then do what the command prints last: {LAST[s.kind](name, slug)}.</p>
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
        {/* Its settings (sunna#222), the witness's alone: shown only from a read he may make. */}
        {coderSettings(s.kind)}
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
        {coders.data && work.data?.caps && <CoderCaps caps={work.data.caps} />}
        {/* The truss daemon's card (`TrussDaemon`), passed in by Connections. */}
        {daemon}
      </section>
      {rest.map(setup)}
      <Said said={act.said} />
    </Card>
  );
}

// ---- Her coder's roles (sunna#218; contract §4.2)

export const CAP_MIN = 1;
export const CAP_MAX = 16;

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
        <button type="button" className={css.primary} disabled={act.busy || !capOk} onClick={() => void act.run(() => api.setCoders(id, { ...draft, primary }).then(answered))}>
          Save the roles
        </button>
      </div>
      {coders.limited.map((l) => (
        <div key={l.runtime} className={css.row} aria-label={`${runtimeName(l.runtime)} limited`}>
          <p className={css.text}>
            {runtimeName(l.runtime)} is limited since {new Date(l.since).toLocaleString()}; {resetWords(l.reset)}.
          </p>
          <button type="button" className={css.secondary} disabled={act.busy} onClick={() => void act.run(() => api.clearCoderLimit(id, l.runtime).then(answered))}>
            Clear limit
          </button>
        </div>
      ))}
      <Said said={act.said} />
    </fieldset>
  );
}

const draftOf = (c: Coders): CodersSet => ({ primary: c.primary ?? CODER_RUNTIMES[0], secondaries: c.secondaries.slice(0, 1), fallback: c.fallback, cap: c.cap });
