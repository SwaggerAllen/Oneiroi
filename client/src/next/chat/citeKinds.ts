import { useQuery } from '@tanstack/react-query';
import { useMemo } from 'react';
import { api } from '../../api/client';
import { recordsKey } from '../records/keys';
import { RECORD_KINDS, table, type Table } from '../shell/citation';
import { isResident, useSubject, type Subject } from '../state/resident';
import type { ScreenKind } from '../shell/paths';

/**
 * The kinds the grammar reads prose with on the subject's screens
 * (apsu#63, client#38): the record kinds, and on a resident's screens her
 * library's registry, the system's document kinds and her own (the same
 * read, under the same key, as Records' tree). The house and Work have no
 * resident's registry, so there a resident's citation is read only for
 * her record kinds: a document kind the client doesn't know is never a
 * chip. On her screens the folder form is known even before her
 * registry loads, since its kind is outside that registry (client#75).
 */
export function useCiteKinds(): Table {
  const subject = useSubject();
  const resident = isResident(subject) && !!subject.id;
  const library = useQuery({ queryKey: recordsKey(subject.id, 'library'), queryFn: () => api.library(subject.id), enabled: resident });
  const shelf = resident ? library.data?.kinds : undefined;
  return useMemo(() => table(RECORD_KINDS, resident ? ['folder', ...(shelf ?? []).map((k) => k.kind)] : []), [resident, shelf]);
}

/** The screen a subject's content is shown on (client#37). */
export function screenOf(subject: Subject): ScreenKind {
  if (subject.kind === 'house') return { kind: 'house' };
  if (subject.kind === 'work') return { kind: 'work' };
  return { kind: 'resident', slug: subject.slug };
}
