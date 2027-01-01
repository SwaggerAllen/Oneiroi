import { useContext } from 'react';
import { QueryClientContext, useQuery } from '@tanstack/react-query';
import { CopyCitation } from '../shell/CopyCitation';
import { whyFailed, type QueueRecord } from '../../api/client';
import { useQueueSpace } from './queueSpace';
import { spaceApi, spaceRoot, type Space } from './space';

type Target = { kind: string; target: string | number | null; pin?: string | null; header?: boolean };

export function SpaceCopy({ space, ...target }: Target & { space: Space }) {
  const shelf = useQuery({ queryKey: [...spaceRoot(space), 'name'], queryFn: () => spaceApi(space).shelf(0), staleTime: 60000 });
  const name = space.kind === 'house' ? 'the house shelf' : 'the succession shelf';
  const scopeReason = shelf.isPending ? `Reading ${name}…` : shelf.isError ? `Couldn't read ${name} — ${whyFailed(shelf.error)}` : undefined;
  return <CopyCitation scopeReason={scopeReason} scope={space.kind + '/' + (shelf.data?.slug ?? '')} {...target} />;
}

export function QueueCopy(props: Target) {
  const { space } = useQueueSpace();
  return useContext(QueryClientContext) ? <SpaceCopy space={space} {...props} /> : null;
}

// The read supplies the target independently of its spelling in the slot.
// A PR never takes the commit at which a reviewer approved it.
export function SlotCopy({ target, pin }: { target: QueueRecord['target']; pin?: string | null }) {
  if (!target) return <CopyCitation scope="" kind="" target={null} />;
  return <CopyCitation scope={target.scope} kind={target.kind} target={target.ref} pin={target.kind === 'pr' ? null : pin} />;
}
