import { documentParts } from '../copy';
import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../../api/client';
import { residentKey } from '../../state/keys';
import { form, type Who } from './reads';
import { useServerName } from '../serverName';
import { proposalAddress, proposalWords } from './promote';
import * as css from './picker.css';


/**
 * Propose promotion (client#51): her witness asks the document's owner, by
 * a letter he edits, addresses and confirms, to promote the commit he
 * cites. It promotes nothing; the letter goes by the route his letters
 * already use, and the button reads "Proposed" until this closes.
 */
export function ProposePromotion({ owner, title, citation, commit, inHouse = false }: { owner: Who; title: string; citation: string; commit: string; inHouse?: boolean }) {
  const [open, setOpen] = useState(false);
  const [sent, setSent] = useState(false);
  const [busy, setBusy] = useState(false);
  const [said, setSaid] = useState<string | null>(null);
  const [text, setText] = useState(() => proposalWords(title, citation, commit));
  const [to, setTo] = useState<string | null>(null);
  const addresses = useQuery({ queryKey: residentKey(owner.id, 'letter-addresses'), queryFn: () => api.letterAddresses(owner.id), enabled: open });
  const list = addresses.data ?? [];
  const address = to ?? proposalAddress(list, inHouse);
  if (sent) {
    return (
      <button type="button" className={css.button} disabled>
        Proposed
      </button>
    );
  }
  if (!open) {
    return (
      <button type="button" className={css.button} onClick={() => setOpen(true)}>
        Propose promotion
      </button>
    );
  }
  const send = () => {
    setBusy(true);
    setSaid(null);
    api
      .sendLetter(owner.id, address, text)
      .then(() => setSent(true))
      .catch((e: unknown) => setSaid(e instanceof Error ? e.message : "The letter didn't go."))
      .finally(() => setBusy(false));
  };
  return (
    <div className={css.letter} role="group" aria-label={`A letter to ${owner.name}`}>
      <label className={css.note}>
        To{' '}
        <select className={css.select} value={address} onChange={(e) => setTo(e.target.value)} aria-label="Address">
          {list.map((a) => (
            <option key={a} value={a}>
              {a}
            </option>
          ))}
        </select>
      </label>
      <textarea className={css.letterBox} value={text} onChange={(e) => setText(e.target.value)} aria-label={`Your letter to ${owner.name}`} />
      {said && <p className={css.reason}>{said}</p>}
      <div className={css.actions}>
        <button type="button" className={css.button} onClick={() => setOpen(false)}>
          Don't send
        </button>
        <button type="button" className={css.primary} disabled={busy || !address || !text.trim()} onClick={send}>
          Send the letter
        </button>
      </div>
    </div>
  );
}

/**
 * Propose promotion where a citation of her document opens (client#51):
 * shown to her own witness only while the document reads `promotable`; a
 * refusal of the reach read (404 for anyone not her witness) shows nothing.
 */
export function ProposeFromReach({ owner, path, pin = null }: { owner: Who; path: string; pin?: string | null }) {
  const server = useServerName();
  const reach = useQuery({ queryKey: residentKey(owner.id, 'household-reach', path), queryFn: () => api.householdReach(owner.id, [path]), retry: false });
  const doc = reach.data?.documents.find((d) => d.path === path);
  if (!doc || doc.reach !== 'promotable') return null;
  const commit = pin ?? doc.commit;
  if (!commit) return null;
  const formed = form({ scope: owner.slug, ...documentParts(path) }, commit, server);
  if (!('ok' in formed)) return null;
  return <ProposePromotion owner={owner} title={path} citation={formed.ok} commit={commit} />;
}
