import { createContext, useContext } from 'react';
import { isResident, useSubject } from '../../state/resident';
import type { Who } from './reads';

/**
 * The workspace an input is in (client#50): the house, a resident's, or a
 * succession's, whose files are not searched and whose readers are its
 * roster, so its picker searches the house, shows no filter and says so.
 */
export type CiteScope = { kind: 'house' } | { kind: 'resident'; who: Who } | { kind: 'succession' };

/** Set around a screen whose inputs are not in the subject's own workspace: a succession's pages. */
export const CiteScopeContext = createContext<CiteScope | null>(null);

/** The workspace of the input on screen: the context's, else the subject's (the house and Work are the house's). */
export function useCiteScope(): CiteScope {
  const given = useContext(CiteScopeContext);
  const subject = useSubject();
  if (given) return given;
  if (!isResident(subject) || !subject.id) return { kind: 'house' };
  return { kind: 'resident', who: { id: subject.id, slug: subject.slug, name: subject.name } };
}

/** The scope a Recent entry is kept under. */
export const scopeName = (s: CiteScope) => (s.kind === 'resident' ? `resident:${s.who.slug}` : s.kind);

export const SUCCESSION_WORDS = 'Not everyone here may be able to open this';
