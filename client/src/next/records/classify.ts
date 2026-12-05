import type { RecordClassKind, RecordClassProposal } from '../../api/client';
import { recordsKey } from './keys';

// The classification proposal's words and reads (seshat#103,
// kumbukumbu#135), pure, shared by the document viewer and her records.

export type Whose = 'witness' | 'resident';

/** Whose life a classification names, as the witness reads it. */
export const whoseWords = (person: string | null, name: string) => (person?.startsWith('resident:') ? `${name}'s` : 'yours');

/** What a waiting proposal says, the same line for a document (seshat#103) and a record (kumbukumbu#135). */
export const proposedLine = (domain: string | null, name: string) => `Proposed: ${domain ?? 'the common room'}, waiting on ${name}`;

/** The witness's proposals waiting on her records, one read for every record on the page. */
export const recordProposalsKey = (residentId: string) => recordsKey(residentId, 'record-proposals');

/** The proposal waiting on this record, if one is. */
export const waitingOn = (proposals: RecordClassProposal[] | undefined, kind: RecordClassKind, id: string) =>
  (proposals ?? []).find((p) => p.kind === kind && p.id === id) ?? null;
