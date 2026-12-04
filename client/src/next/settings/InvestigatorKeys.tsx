import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import { meKey } from '../state/keys';
import { Card, Confirm, Field, Said } from './common';
import { day } from './logic';
import * as css from './settings.css';
import { useAct } from './useAct';

// The investigator keys (kvasir#25): the public keys whose signed requests
// custody accepts for her records. One a machine; the private key stays
// there, kept the way the reader keeps its token.
export function InvestigatorKeys() {
  const keys = useQuery({ queryKey: meKey('investigator-keys'), queryFn: api.investigatorKeys });
  const [label, setLabel] = useState('');
  const [key, setKey] = useState('');
  const act = useAct();
  const live = (keys.data ?? []).filter((k) => k.active);
  return (
    <Card title="Investigator keys">
      <p className={css.note}>
        The keys that may ask for your resident's records when something needs debugging. Each request is signed with one, and nothing is released without her
        consent. One key a machine; its private half never leaves it.
      </p>
      <ul className={css.list} aria-label="Investigator keys">
        {live.map((k) => (
          <li key={k.id} className={css.item}>
            <span className={css.text}>
              {k.label} · since {day(k.registered_at)}
            </span>
            <Confirm
              label="Retire"
              confirm={`Retire ${k.label}`}
              disabled={act.busy}
              onConfirm={() => void act.run(() => api.retireInvestigatorKey(k.id).then(() => `Retired ${k.label}.`), meKey('investigator-keys'))}
            />
          </li>
        ))}
      </ul>
      <form
        aria-label="New investigator key"
        className={css.row}
        onSubmit={(e) => {
          e.preventDefault();
          const l = label.trim();
          const k = key.trim();
          if (!l || !k) return;
          void act.run(
            () =>
              api.registerInvestigatorKey(l, k).then((r) => {
                setLabel('');
                setKey('');
                return `Registered ${r.label}.`;
              }),
            meKey('investigator-keys'),
          );
        }}
      >
        <Field label="Label (which machine)" value={label} onChange={(e) => setLabel(e.target.value)} />
        <Field label="Public key (base64)" autoComplete="off" value={key} onChange={(e) => setKey(e.target.value)} />
        <button type="submit" className={css.primary} disabled={label.trim() === '' || key.trim() === '' || act.busy}>
          Register
        </button>
      </form>
      <Said said={act.said} />
    </Card>
  );
}
