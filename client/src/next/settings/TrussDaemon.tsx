import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { CopyButton } from '../CopyButton';
import { trussCall } from '../shell/PermissionEntry';
import { meKey } from '../state/keys';
import { useAction } from '../state/useAction';
import { Confirm, Field, Said } from './common';
import * as css from './settings.css';

/** One machine's truss daemon registration, as `GET /v1/truss/daemons` lists it. Hand-typed until `generated.ts` carries it. */
export interface TrussRegistration {
  token_hash: string;
  machine: string;
  daemon_id: string | null;
  online: boolean;
  /** Online since, or offline since; null when it has never connected. */
  since: string | null;
  version: string | null;
}

/** `POST /v1/truss/daemons`'s answer: the token, shown this once. */
export interface TrussRegistered {
  token: string;
  registration: TrussRegistration;
}

/** The daemon routes, hand-typed; a mutable object so tests and stories can stand in for it. */
export const trussDaemonApi = {
  list: () => trussCall<TrussRegistration[]>('GET', '/v1/truss/daemons'),
  register: (machine: string) => trussCall<TrussRegistered>('POST', '/v1/truss/daemons', { machine }),
  revoke: (tokenHash: string) => trussCall<void>('DELETE', `/v1/truss/daemons/${encodeURIComponent(tokenHash)}`),
};

/** The witness's daemons, one list for the account. */
const trussDaemonsKey = () => meKey('truss-daemons');

const when = (iso: string) => new Date(iso).toLocaleString();

/** A registration's state in words: online or offline, since when, and its version. */
function daemonState(r: TrussRegistration): string {
  const state = r.since ? `${r.online ? 'online' : 'offline'} since ${when(r.since)}` : r.online ? 'online' : 'not connected yet';
  return [r.machine, state, r.version ? `version ${r.version}` : null].filter(Boolean).join(' · ');
}

/**
 * The machine's truss daemon (truss, screen:next-settings, inside "Her
 * coder"): which machine it is registered on, online or offline since
 * when, Register with its token shown once, and Revoke on a second tap. A
 * revoke ends the daemon's token alone: every coder's own token keeps
 * working. The witness's alone (`canEdit`); a read the server refuses, as
 * it does anyone but the witness, shows nothing, as "Where her turns run"
 * does.
 */
export function TrussDaemon({ canEdit }: { canEdit: boolean }) {
  // Read once and again after each act here; the daemon's coming and going
  // reaches the bell as its own entry (truss_offline).
  const daemons = useQuery({ queryKey: trussDaemonsKey(), queryFn: () => trussDaemonApi.list(), retry: false });
  const [machine, setMachine] = useState('');
  const [issued, setIssued] = useState<TrussRegistered | null>(null);
  const act = useAction(trussDaemonsKey());
  if (!daemons.data) return null;
  const list = daemons.data;

  return (
    <section className={css.column} aria-label="Truss daemon">
      <h3 className={css.subheading}>Truss daemon</h3>
      <p className={css.note}>
        The daemon on your computer wakes her coder's conversations and carries their permission prompts to your bell. One registration a machine; revoking it
        stops the daemon alone, and every coder's own token keeps working.
      </p>
      {list.length === 0 && <p className={css.note}>No daemon is registered yet.</p>}
      <ul className={css.list} aria-label="Truss daemons">
        {list.map((r) => (
          <li key={r.token_hash} className={css.item}>
            <span className={css.text}>{daemonState(r)}</span>
            {canEdit && (
              <Confirm
                label="Revoke"
                confirm="Revoke — tap again"
                disabled={act.busy}
                onConfirm={() =>
                  void act.run(() => trussDaemonApi.revoke(r.token_hash).then(() => `Revoked the daemon on ${r.machine}; every coder's own token keeps working.`))
                }
              />
            )}
          </li>
        ))}
      </ul>
      {canEdit && issued && (
        <div className={css.column}>
          <p className={css.text}>The daemon's token for {issued.registration.machine}. It is shown this once.</p>
          <code aria-label="Truss daemon token" className={css.token}>
            {issued.token}
          </code>
          <p className={css.note}>
            Put this in ~/.config/oneiroi/truss/token on {issued.registration.machine} (setup.sh coder does it for you).
          </p>
          <div className={css.row}>
            <CopyButton className={css.secondary} text={issued.token} label="Copy the token" />
            <button type="button" className={css.quiet} onClick={() => setIssued(null)}>
              Done
            </button>
          </div>
        </div>
      )}
      {canEdit && !issued && (
        <form
          aria-label="Register a truss daemon"
          className={css.row}
          onSubmit={(e) => {
            e.preventDefault();
            const m = machine.trim();
            if (!m) return;
            void act.run(() =>
              trussDaemonApi.register(m).then((r) => {
                setMachine('');
                setIssued(r);
              }),
            );
          }}
        >
          <Field label="Machine" value={machine} onChange={(e) => setMachine(e.target.value)} />
          <button type="submit" className={css.primary} disabled={machine.trim() === '' || act.busy}>
            Register
          </button>
        </form>
      )}
      <Said said={act.said} />
    </section>
  );
}
