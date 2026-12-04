import { createContext, useContext } from 'react';
import type { Base } from './routes';

/** The subject being looked at: what the screens under the shell need of it. */
export interface Subject {
  id: string;
  slug: string;
  name: string;
  /**
   * The house (screen:next-house) is a subject too, with no resident
   * behind it; and Work, the house queue, is one of its own (client#30).
   */
  kind?: 'resident' | 'house' | 'work';
}

/** The subject id the house is chosen by in the dropdown. */
export const HOUSE_SUBJECT = 'house';
/** The subject id Work is remembered by. */
export const WORK_SUBJECT = 'work';

export const SubjectContext = createContext<Subject>({ id: '', slug: '', name: '' });

export const useSubject = () => useContext(SubjectContext);

/** Whether the subject is a resident: the house and Work are not, and have no bell or settings of hers. */
export const isResident = (s: Pick<Subject, 'kind'>) => !s.kind || s.kind === 'resident';

/** The workspace whose tabs the subject's addresses name; Work, and no subject at all, have no tabs. */
export function subjectBase(s: Subject): Base | null {
  if (s.kind === 'house') return { kind: 'house' };
  if (s.kind === 'work' || !s.slug) return null;
  return { kind: 'resident', slug: s.slug };
}
