import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api, type RecordClassKind } from '../../api/client';
import { declaredDomains } from '../chat/domains';
import { soulKey } from '../soul/keys';
import { useAction } from '../state/useAction';
import { proposedLine, recordProposalsKey, waitingOn, whoseWords, type Whose } from './classify';
import * as css from './records.css';
import { recordsKey } from './keys';

/**
 * His proposal of a classification (seshat#103, kumbukumbu#135): one of
 * the declared domains (a dropdown, never free text, kumbukumbu#90) or
 * the common room, whose life, and why. It classifies nothing; it waits
 * on her answer. A refusal is the server's line, by its check.
 */
export function ProposeDomain({
  residentId,
  name,
  again,
  send,
}: {
  residentId: string;
  name: string;
  /** One is waiting already: the latest replaces it. */
  again: boolean;
  send: (domain: string | null, whose: Whose, note: string) => Promise<unknown>;
}) {
  const [open, setOpen] = useState(false);
  const [domain, setDomain] = useState('');
  const [whose, setWhose] = useState<Whose>('witness');
  const [note, setNote] = useState('');
  const agreement = useQuery({ queryKey: soulKey(residentId, 'agreement'), queryFn: () => api.agreement(residentId), enabled: open });
  const domains = declaredDomains(agreement.data?.domains, null);
  // The records tab's root: a document's row and the records' proposals are read again.
  const propose = useAction(recordsKey(residentId));
  return (
    <>
      <button type="button" className={css.quiet} aria-expanded={open} onClick={() => setOpen(!open)}>
        {again ? 'Propose again' : 'Propose a domain'}
      </button>
      {open && (
        <span className={css.restore} style={{ flexBasis: '100%' }}>
          <select className={css.input} aria-label="Domain" value={domain} onChange={(e) => setDomain(e.target.value)}>
            <option value="">the common room</option>
            {domains.map((d) => (
              <option key={d} value={d}>
                {d}
              </option>
            ))}
          </select>
          {domain && (
            <select className={css.input} aria-label="Whose life" value={whose} onChange={(e) => setWhose(e.target.value as Whose)}>
              <option value="witness">yours</option>
              <option value="resident">{name}'s</option>
            </select>
          )}
          <input className={css.input} aria-label="Why" placeholder="Why (she reads this)" value={note} onChange={(e) => setNote(e.target.value)} />
          <button
            type="button"
            className={css.action}
            disabled={propose.busy}
            onClick={() => void propose.run(() => send(domain || null, whose, note.trim()).then(() => (setOpen(false), setNote(''))))}
          >
            Propose
          </button>
        </span>
      )}
      {propose.said && <span className={css.note}>{propose.said.text}</span>}
    </>
  );
}

/**
 * His proposal on one of her records, a journal row (`<day>/<n>`), a
 * letter or a letter to her next self (kumbukumbu#135), as the document
 * viewer has it (seshat#103): the one waiting, and a way to propose. Her
 * answer settles it; the route lists only what waits, so an answered one
 * leaves the line.
 */
export function RecordClass({ residentId, kind, id, name }: { residentId: string; kind: RecordClassKind; id: string; name: string }) {
  const proposals = useQuery({ queryKey: recordProposalsKey(residentId), queryFn: () => api.recordClassificationProposals(residentId) });
  const p = waitingOn(proposals.data, kind, id);
  return (
    <div className={css.meta} aria-label={`Classification of ${kind.replace('_', ' ')} ${id}`}>
      {p && `${proposedLine(p.domain, name)}${p.domain ? ` (${whoseWords(p.person, name)})` : ''} `}
      <ProposeDomain residentId={residentId} name={name} again={!!p} send={(domain, whose, note) => api.proposeRecordClassification(residentId, kind, id, domain, whose, note)} />
    </div>
  );
}
