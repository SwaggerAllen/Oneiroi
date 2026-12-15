import { useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import type { ClaudeCodeCaps, CoderFallback, Coders, CoderSettings, CoderSettingsSet } from '../../api/types';
import { workHref } from '../house/workRoutes';
import { runtimeName } from '../shell/CoderNotice';
import { useSubject } from '../state/resident';
import { Field, Said, Select } from './common';
import { capsLine, settingsKey } from './logic';
import * as css from './settings.css';
import { useAct } from './useAct';

// Her coder's settings, one set per runtime on its card (sunna#222): the
// witness's alone, read by her coder's launcher and delegate at each
// start (dioscuri#19), so a change applies at the next start. She reads
// them and cannot change them; a refused read shows none of it, as the
// roles' control does.

/** The models the select offers besides the runtime's own default; anything else is typed under "Another model". */
export const MODEL_ALIASES: Record<string, string[]> = { 'claude-code': ['opus', 'sonnet', 'haiku'], codex: [] };

/** What the server takes as a model name (contract §1). */
export const MODEL_PATTERN = /^[A-Za-z0-9][A-Za-z0-9._:/[\]-]{0,99}$/;

const OTHER = '__other';
const DEFAULT = '';

/** A runtime's settings as the form holds them: a model is the default (''), an alias, or typed under Another model. */
interface Draft {
  permissions: 'auto' | 'ask';
  primary: string;
  primaryOther: boolean;
  secondary: string;
  secondaryOther: boolean;
  network: boolean | null;
}

const draftOf = (s: CoderSettings): Draft => {
  const aliases = MODEL_ALIASES[s.runtime] ?? [];
  const other = (m: string | null) => m !== null && !aliases.includes(m);
  return {
    permissions: s.permissions,
    primary: s.primary_model ?? DEFAULT,
    primaryOther: other(s.primary_model),
    secondary: s.secondary_model ?? DEFAULT,
    secondaryOther: other(s.secondary_model),
    network: s.network,
  };
};

/** What was saved, as a key: when it was set and its values, never the last read or the fallbacks. */
const savedKey = (s: CoderSettings): string => JSON.stringify([s.set_at, s.permissions, s.primary_model, s.secondary_model, s.network]);

const modelOf = (m: string): string | null => (m.trim() === '' ? null : m.trim());

/** The whole set a save sends (contract §1): network null on a runtime without one. */
export const setOf = (d: Draft): CoderSettingsSet => ({ permissions: d.permissions, primary_model: modelOf(d.primary), secondary_model: modelOf(d.secondary), network: d.network });

/** A time in the card's words: the time of day when it is today, else the date and time; a clock string that isn't a time, as given. */
export function when(at: string): string {
  const d = new Date(at);
  if (Number.isNaN(d.getTime())) return at;
  const hm = d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
  return d.toDateString() === new Date().toDateString() ? hm : `${d.toLocaleDateString()} ${hm}`;
}

const commandWord = (c: 'launcher' | 'delegate') => (c === 'launcher' ? 'The launcher' : 'The delegate');

const REASONS: Record<CoderFallback['reason'], string> = {
  unreachable: "because Oneiroi couldn't be reached",
  refused: 'because Oneiroi refused the read',
  malformed: "because Oneiroi's answer couldn't be read",
};

/** One reported fallback in a line: which command, cache or defaults, when on the machine's clock, why, and when it was reported. */
export const fallbackLine = (f: CoderFallback): string =>
  `${commandWord(f.command)} started ${f.used === 'cache' ? 'on its cached settings' : 'on the defaults'}${f.mode === 'ask' ? ' (Ask me)' : f.mode === 'auto' ? ' (Auto)' : ''} at ${when(f.at)} ${REASONS[f.reason]}; reported at ${when(f.reported_at)}.`;

/** The last good read in a line, or that there has been none. */
export const lastReadLine = (s: CoderSettings): string =>
  s.last_read ? `Last read by the ${s.last_read.by} at ${when(s.last_read.at)}.` : 'Not read yet: its commands read these at their next start.';

/** What a runtime's next start runs on, in words. */
export function settingsWords(s: Pick<CoderSettings, 'permissions' | 'primary_model' | 'secondary_model' | 'network'>): string {
  const model = (m: string | null) => m ?? 'its own default';
  const parts = [
    `permissions ${s.permissions === 'ask' ? 'Ask me' : 'Auto'}`,
    `the primary's model ${model(s.primary_model)}`,
    `a secondary's model ${model(s.secondary_model)}`,
  ];
  if (s.network !== null) parts.push(`network in the sandbox ${s.network ? 'on' : 'off'}`);
  return parts.join('; ');
}

/** A runtime's settings saved, in a line. */
export const settingsSaid = (runtime: string, next: Coders): string => {
  const s = next.settings.find((x) => x.runtime === runtime);
  return s ? `${runtimeName(runtime)}: ${settingsWords(s)}. It applies at the next start.` : `${runtimeName(runtime)}'s settings saved.`;
};

/** A model select: the runtime's own default, its aliases, or another model typed. */
function ModelSelect({
  label,
  runtime,
  value,
  other,
  onChange,
}: {
  label: string;
  runtime: string;
  value: string;
  other: boolean;
  onChange: (value: string, other: boolean) => void;
}) {
  const aliases = MODEL_ALIASES[runtime] ?? [];
  return (
    <>
      <Select label={label} value={other ? OTHER : value} onChange={(v) => (v === OTHER ? onChange(other ? value : '', true) : onChange(v, false))}>
        <option value={DEFAULT}>{runtimeName(runtime)}&apos;s own default</option>
        {aliases.map((a) => (
          <option key={a} value={a}>
            {a}
          </option>
        ))}
        <option value={OTHER}>Another model…</option>
      </Select>
      {other && <Field label={`${label}: the model's name`} value={value} onChange={(e) => onChange(e.target.value, true)} />}
    </>
  );
}

/**
 * One runtime's settings, the witness's alone (sunna#222): Permissions,
 * the primary's and a secondary's model, Codex's network, saved as one
 * set; the last good read, each reported fallback, a change not read yet,
 * and how to start it as her primary (dioscuri#19, truss#11).
 */
export function CoderSettingsCard({ settings, slug }: { settings: CoderSettings; slug: string }) {
  const { id } = useSubject();
  const queries = useQueryClient();
  const act = useAct();
  const [draft, setDraft] = useState<Draft>(() => draftOf(settings));
  const [seen, setSeen] = useState(() => savedKey(settings));
  // A save (this card's or another tab's) resets the draft to what was
  // saved; a start's read, which changes only the last read and the
  // fallbacks, leaves an unsaved draft alone.
  if (seen !== savedKey(settings)) {
    setSeen(savedKey(settings));
    setDraft(draftOf(settings));
  }
  const runtime = settings.runtime;
  const name = runtimeName(runtime);
  const bad = (m: string) => m.trim() !== '' && !MODEL_PATTERN.test(m.trim());
  const modelsOk = !bad(draft.primary) && !bad(draft.secondary) && !(draft.primaryOther && draft.primary.trim() === '') && !(draft.secondaryOther && draft.secondary.trim() === '');
  const save = () =>
    void act.run(() =>
      api.setCoderSettings(id, runtime, setOf(draft)).then((next) => {
        queries.setQueryData(settingsKey(id, 'coders'), next);
        return settingsSaid(runtime, next);
      }),
    );

  return (
    <fieldset className={css.column} aria-label={`${name}'s settings`} disabled={act.busy}>
      <legend className={css.subheading}>{name}&apos;s settings</legend>
      <p className={css.note}>For {name} as her primary and as a secondary, read by its commands at each start: a change applies at the next start.</p>
      <div className={css.row} role="radiogroup" aria-label="Permissions">
        <span className={css.text}>Permissions</span>
        <label className={css.check}>
          <input type="radio" name={`permissions-${runtime}`} checked={draft.permissions === 'auto'} onChange={() => setDraft({ ...draft, permissions: 'auto' })} /> Auto
        </label>
        <label className={css.check}>
          <input type="radio" name={`permissions-${runtime}`} checked={draft.permissions === 'ask'} onChange={() => setDraft({ ...draft, permissions: 'ask' })} /> Ask me
        </label>
      </div>
      <p className={css.note}>
        {runtime === 'codex'
          ? 'Auto: nothing asks, and its sandbox bounds what it runs. Ask me: its approvals come to your bell.'
          : "Auto: nothing asks. Ask me: Claude Code's own dialog asks, on your phone through Remote Control for her primary and on your bell for a secondary."}
      </p>
      <ModelSelect label="Model for the primary" runtime={runtime} value={draft.primary} other={draft.primaryOther} onChange={(v, o) => setDraft({ ...draft, primary: v, primaryOther: o })} />
      <ModelSelect
        label="Model for a secondary"
        runtime={runtime}
        value={draft.secondary}
        other={draft.secondaryOther}
        onChange={(v, o) => setDraft({ ...draft, secondary: v, secondaryOther: o })}
      />
      <p className={css.note}>A secondary&apos;s model is used only when the primary names none for the run.</p>
      {!modelsOk && <p className={css.refused}>A model&apos;s name is letters, digits and . _ : / [ ] -, starting with a letter or digit, at most 100.</p>}
      {draft.network !== null && (
        <Select label="Network in the Codex sandbox" value={draft.network ? 'on' : 'off'} onChange={(v) => setDraft({ ...draft, network: v === 'on' })}>
          <option value="on">On</option>
          <option value="off">Off</option>
        </Select>
      )}
      <div>
        <button type="button" className={css.primary} disabled={act.busy || !modelsOk} onClick={save}>
          Save {name}&apos;s settings
        </button>
      </div>
      <Said said={act.said} />
      <p className={css.text}>{lastReadLine(settings)}</p>
      {settings.changed_since_read && <p className={css.text}>Changed since the last read; applies at the next start.</p>}
      {settings.fallbacks.length > 0 && (
        <ul className={css.column} aria-label={`${name}'s fallbacks`}>
          {settings.fallbacks.map((f) => (
            <li key={f.id} className={css.text}>
              {fallbackLine(f)}
            </li>
          ))}
        </ul>
      )}
      <p className={css.note}>A start that couldn&apos;t reach Oneiroi says so in its terminal; it shows here after the next start that can.</p>
      <StartIt settings={settings} slug={slug} />
    </fieldset>
  );
}

/**
 * How to start this runtime as her primary, since the session takes over
 * the terminal (dioscuri#19, truss#11): the command, the phone's path to
 * it, what the daemon is for, the settings its next start runs on, and
 * what the daemon note and the fallback line in the terminal mean.
 */
function StartIt({ settings, slug }: { settings: CoderSettings; slug: string }) {
  const codex = settings.runtime === 'codex';
  const command = codex ? `oneiroi-codex ${slug}` : `oneiroi-claude-code ${slug}`;
  return (
    <details>
      <summary className={css.text}>Starting {runtimeName(settings.runtime)} as her primary</summary>
      <div className={css.column}>
        <p className={css.text}>
          In a terminal on the machine her coder is set up on: <code className={css.mono}>{command}</code>
        </p>
        {codex ? (
          <>
            <p className={css.note}>
              Codex runs in the terminal it was started in, with no tmux to attach to: keep that terminal open while it works, and come back to it there. One runs at a time.
            </p>
            <p className={css.note}>
              From your phone: her letters, the bell and, under Ask me, its approvals through the truss daemon. Codex&apos;s own remote control is not turned on: it has not been
              seen reaching the phone with its approvals.
            </p>
            <p className={css.note}>
              The truss daemon is for delegation, a secondary&apos;s permission prompts (and this Codex&apos;s own under Ask me), the wake that types her letters into Codex,
              and starting her primary when a step waits with no conversation open.
            </p>
          </>
        ) : (
          <>
            <p className={css.note}>
              It is held in tmux as oneiroi-{slug}-claude-code: close the terminal and it keeps running; <code className={css.mono}>tmux attach -t oneiroi-{slug}-claude-code</code>{' '}
              brings it back.
            </p>
            <p className={css.note}>
              From your phone: it runs with Remote Control on, as oneiroi-{slug}, so open it from the Claude app&apos;s session list and read and answer it there, with or
              without the truss daemon.
            </p>
            <p className={css.note}>
              The truss daemon is for delegation, a secondary&apos;s permission prompts, the Codex wake, and starting her primary when a step waits with no conversation
              open; not for reaching this conversation, which Remote Control does.
            </p>
          </>
        )}
        <p className={css.note}>Its next start runs on: {settingsWords(settings)}.</p>
        <p className={css.note}>
          &ldquo;The truss daemon did not start&rdquo; (or &ldquo;is not running&rdquo;) in the terminal: the daemon is down, and what it is for waits until it runs
          (~/.oneiroi/truss/truss.log says why); the session itself goes on.
        </p>
        <p className={css.note}>
          &ldquo;The card&apos;s settings could not be read&rdquo; in the terminal: the start ran on the last good read, or on the defaults if there never was one, and
          says why; it shows on this card after the next start that reaches Oneiroi.
        </p>
      </div>
    </details>
  );
}

/** The caps on the steps her coder holds (sunna#215), read only here: they are set in Work. */
export function CoderCaps({ caps }: { caps: ClaudeCodeCaps }) {
  return (
    <div className={css.column} role="group" aria-label="Her coder's caps">
      <p className={css.text}>{capsLine(caps)}</p>
      <p className={css.note}>
        Set in{' '}
        <a className={css.link} href={workHref('')}>
          Work
        </a>
        , not here.
      </p>
    </div>
  );
}
