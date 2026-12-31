// A turn's learning record in words (client#54, client#55): the pure
// readings the shared view and the turn's page share, kept apart from the
// components to be tested. The server decides every right
// (kumbukumbu/edges#4); nothing here filters for privacy.

import { RequestFailed } from '../../api/client';
import type { TurnLearning } from '../../api/types';

/** The one sentence for a record he cannot read, word for word the same however it came about (client#54). */
export const ABSENT = 'No learning record you can read for this turn.';
/** Any other failure: a server error or a lost connection is never "no record". */
export const UNREADABLE = "The record couldn't be read just now.";

const READINGS: Record<string, string> = {
  list: 'A list',
  none: 'Nothing in front of her was used',
  flag: 'The turn called for no memory',
  no_call: 'No feedback call',
};

/** Her feedback's reading in words; a value the client does not know is shown as sent. */
export const readingWords = (reading: string) => READINGS[reading] ?? reading;

const PROVENANCES: Record<string, string> = { live: 'live', historical: 'from before feedback every turn' };

/** Where the reading came from, in words; shown only when the server sent it. */
export const provenanceWords = (provenance: string) => PROVENANCES[provenance] ?? provenance;

/** "2 later feedback calls skipped", or nothing at zero. */
export const duplicatesLine = (n: number | undefined) =>
  n && n > 0 ? `${n} later feedback call${n === 1 ? '' : 's'} skipped` : null;

/**
 * An answer that holds no fact and no learning record (no reading and no
 * settlement failure) reads as not found, run or not (kumbukumbu/edges#4's
 * reduced answer): judged on the whole answer, before any view narrows it.
 */
export const isAbsent = (record: TurnLearning) =>
  record.facts.length === 0 && record.reading == null && record.settlement_failure == null;

/** What a failed read says: not found is the one sentence, anything else is a failed read. */
export const failureWords = (error: unknown) =>
  error instanceof RequestFailed && error.status === 404 ? ABSENT : UNREADABLE;

/** A bookmark's number, sent as a number or as `bookmark/<n>`; null for any other record. */
export function bookmarkNumber(value: string | number): number | null {
  if (typeof value === 'number') return Number.isInteger(value) && value > 0 ? value : null;
  const m = /^bookmark\/(\d+)$/.exec(value);
  return m ? Number(m[1]) : null;
}

/** A change's end as a citation: a bare number is a bookmark's (kumbukumbu#220). */
export const endpoint = (value: string | number) => (typeof value === 'number' ? `bookmark/${value}` : value);
