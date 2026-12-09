import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import { CopyButton } from '../CopyButton';
import { useSubject } from '../state/resident';
import { Card, Field, Said } from './common';
import { day, settingsKey, setupCommand } from './logic';
import * as css from './settings.css';
import { useAct } from './useAct';

// The things a resident has on the witness's computer, a Mac or WSL2 on
// Windows (dioscuri#8, dioscuri#13; the witness, 2026-11-16: "setting up
// one resident vs setting up two would ideally have identical steps"):
// each is one token and one command, the same for every resident and on
// either machine. The coding agent (dioscuri#15) is the writing room's
// twin with the shell and files, under a configuration of its own.
const SETUPS = [
  {
    kind: 'writer' as const,
    adapter: 'writing-room',
    role: 'brain',
    title: 'Writing room',
    words: (n: string) => `Claude Code with ${n}'s memory, for writing and research as she goes. Nothing in it can answer people, post or change who she is.`,
  },
  {
    kind: 'coder' as const,
    adapter: 'coding-agent',
    role: 'brain',
    title: 'Coding agent',
    words: (n: string) =>
      `Claude Code with ${n}'s memory and the shell and files of its own folder, where her Claude Code does the code steps the queue hands it. Claude Code asks you before each command or edit, as it always does.`,
  },
  {
    kind: 'reader' as const,
    adapter: 'scrape',
    role: 'reader',
    title: 'Reader',
    words: (n: string) => `Reads ${n}'s mail and Substack, researches and fetches for her, and sends the replies you approve. It never speaks as her.`,
  },
  {
    kind: 'runner' as const,
    adapter: 'runner',
    role: 'runner',
    title: 'Runner',
    words: (n: string) =>
      `Runs ${n}'s turns on this computer through your own Claude subscription, with her tools and nothing else. Her turns go to it once you choose the runner under "Where her turns run".`,
  },
];

type Kind = (typeof SETUPS)[number]['kind'];

// What each installer prints last, in words.
const LAST: Record<Kind, (name: string) => string> = {
  writer: () => 'sign in to Claude once, then start the room',
  coder: () => 'sign in to Claude once in its own configuration, clone the repositories it works on into its folder, then start it',
  reader: (name) => `sign in to Substack as ${name} once, then load its two jobs`,
  runner: () => 'sign in to Claude once in its own configuration, with the subscription her turns will use, then load its job',
};

export function OnYourComputer() {
  const { id, slug, name } = useSubject();
  const adapters = useQuery({ queryKey: settingsKey(id, 'adapters'), queryFn: () => api.adapters(id) });
  const [issued, setIssued] = useState<{ kind: Kind; token: string } | null>(null);
  const [substack, setSubstack] = useState('');
  const [email, setEmail] = useState('');
  const act = useAct();
  const origin = typeof window === 'undefined' ? '' : window.location.origin;
  const live = (a: string) => (adapters.data ?? []).find((x) => x.adapter === a && !x.revoked_at);

  return (
    <Card title="On your computer">
      <p className={css.note}>
        Each is set up the same way for any resident: make its token here, run the command in a terminal, and paste the token when it asks. Each resident gets her own,
        so two never share a token or wait on each other.
      </p>
      <p className={css.note}>The same command works on a Mac and in a WSL2 shell on Windows.</p>
      {SETUPS.map((s) => {
        const held = live(s.adapter);
        const open = issued?.kind === s.kind;
        const command = setupCommand(origin, s.kind, slug, id, { substack, email });
        return (
          <section key={s.kind} className={css.column} aria-label={s.title}>
            <h3 className={css.subheading}>{s.title}</h3>
            <p className={css.note}>{s.words(name)}</p>
            {held && !open && <p className={css.note}>Set up since {day(held.registered_at)}. Setting it up again replaces its token, and the old one stops at once.</p>}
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
                    )
                  }
                >
                  {held ? `Set up the ${s.title.toLowerCase()} again` : `Set up the ${s.title.toLowerCase()}`}
                </button>
              </div>
            )}
          </section>
        );
      })}
      <Said said={act.said} />
    </Card>
  );
}
