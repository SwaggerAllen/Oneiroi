import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { Fragment, useId } from 'react';
import { Dialog, Heading, Modal, ModalOverlay } from 'react-aria-components';
import type { BacklogEntry, QueueSortPreview, QueueTask } from '../../api/types';
import { saidOf } from '../settings/logic';
import * as css from '../settings/settings.css';
import * as sheet from '../shell/overlays.css';
import { backlogArrangementKey, settleArrangement, useQueueSpace } from './queueSpace';
import { nameOf, type Names } from './queueText';
import * as w from './work.css';
import { useWorkNav, workHref, workPath } from './workRoutes';

const leftoverReason = {
  complete: 'is complete',
  dropped: 'was dropped',
  release: 'is at its release',
};

type Props = {
  batch: number;
  witness: boolean;
  tasks: Map<number, QueueTask>;
  names: Names;
  last: Extract<BacklogEntry, { kind: 'batch' }>['last_sort'];
  onClose: () => void;
};

/** A preview belongs to this opening of the sheet. A live notice refreshes
 * the backlog, never the proposal the person is about to accept (sunna#247). */
export function DependencySort({ batch, witness, tasks, names, last, onClose }: Props) {
  const { key, api } = useQueueSpace();
  const queries = useQueryClient();
  const preview = useQuery({
    queryKey: [...key, 'sort-preview', batch, useId()],
    queryFn: () => api.queueSortPreview(batch),
    staleTime: 'static',
    gcTime: 0,
  });
  const apply = useMutation({
    mutationKey: backlogArrangementKey(key),
    scope: { id: JSON.stringify(backlogArrangementKey(key)) },
    mutationFn: ({ members, waits, leftovers }: QueueSortPreview) => api.queueApplySort(batch, { members, waits, leftovers }),
    onSettled: (data) => settleArrangement(queries, key, [...key, 'backlog'], data?.backlog),
  });
  const proposal = preview.data;
  const already = proposal?.proposed?.every((n, i) => n === proposal.members[i]);
  const error = preview.error ?? apply.error;

  return (
    <ModalOverlay className={sheet.overlay} isOpen onOpenChange={(open) => !open && onClose()} isDismissable={!apply.isPending} isKeyboardDismissDisabled={apply.isPending}>
      <Modal className={sheet.modal}>
        <Dialog className={sheet.dialog} aria-label={`Sort batch ${batch} by dependencies`}>
          <Heading slot="title" className={sheet.title}>Sort by dependencies · Batch {batch}</Heading>
          <div className={sheet.body}>
            <div className={css.column}>
              {last && (
                <details>
                  <summary className={css.note}>Last sorted by dependencies: by {nameOf(names, last.actor)}, <time dateTime={last.at}>{new Date(last.at).toLocaleString()}</time></summary>
                  <p className={css.note}>Before: #{last.before.join(', #')}</p>
                  <p className={css.note}>After: #{last.after.join(', #')}</p>
                </details>
              )}
              {preview.isFetching && <p role="status">Reading waits…</p>}
              {apply.isSuccess && <p role="status">Order applied.</p>}
              {proposal && !preview.isFetching && !apply.isSuccess && (
                <>
                  {proposal.proposed ? <Orders preview={proposal} tasks={tasks} /> : <Cycles paths={proposal.cycles} />}
                  {already && <p role="status">Already in dependency order</p>}
                  {proposal.leftovers.length > 0 && (
                    <section>
                      <h3 className={css.subheading}>Leftover waits, not counted</h3>
                      {proposal.leftovers.map(({ task, on, reason }) => (
                        <p className={css.note} key={`${task}-${on}`}>#{task} on #{on} (#{on} {leftoverReason[reason]})</p>
                      ))}
                    </section>
                  )}
                </>
              )}
            </div>
          </div>
          {error && <p role="alert" className={css.refused}>{saidOf(error)}</p>}
          {!witness && <p className={css.note}>Only a witness applies a sort.</p>}
          <div className={css.row}>
            {error ? (
              <button type="button" className={css.primary} onClick={() => { apply.reset(); void preview.refetch(); }}>Recompute</button>
            ) : proposal && !preview.isFetching && !already && !apply.isSuccess && (
              <button type="button" className={css.primary} disabled={!witness || !proposal.proposed || apply.isPending} onClick={() => apply.mutate(proposal)}>
                {apply.isPending ? 'Saving backlog…' : 'Apply this order'}
              </button>
            )}
            <button type="button" className={css.secondary} disabled={apply.isPending} onClick={onClose}>{apply.isSuccess ? 'Close' : 'Cancel'}</button>
          </div>
        </Dialog>
      </Modal>
    </ModalOverlay>
  );
}

function Orders({ preview, tasks }: { preview: QueueSortPreview; tasks: Props['tasks'] }) {
  const { proposed, members, reasons } = preview;
  if (!proposed) return null;
  const why = new Map(reasons.map(([task, ...path]) => [path.at(-1), `#${task} waits on #${path.join(', which waits on #')}`]));
  const positions = new Map(members.map((n, index) => [n, index]));
  const order = (numbers: number[], label: string) => (
    <section>
      <h3 className={css.subheading}>{label}</h3>
      <ol className={w.sortList} aria-label={label}>
        {numbers.map((n, i) => {
          const delta = (positions.get(n) ?? i) - i;
          return (
            <li key={n}>
              #{n} {tasks.get(n)?.title}
              {delta !== 0 && <strong className={w.standingMove}>{delta > 0 ? `↑${delta}` : `↓${-delta}`}</strong>}
              {numbers === proposed && why.has(n) && <p className={css.note}>{why.get(n)}</p>}
            </li>
          );
        })}
      </ol>
    </section>
  );
  return (
    <>
      <p className={css.note}>Going down your current order, each task's prerequisites are pulled up to just before it. Everything else keeps its order, except where a pulled-up task passes it.</p>
      <div className={w.sortOrders}>
        {order(proposed, 'Proposed order')}
        {order(members, 'Current order')}
      </div>
    </>
  );
}

function Cycles({ paths }: { paths: number[][] }) {
  const nav = useWorkNav();
  const link = (n: number) => <a href={workHref(workPath.task(n))} onClick={(event) => { event.preventDefault(); nav(workPath.task(n)); }}>#{n}</a>;
  const list = (
    <ol className={w.sortList}>
      {paths.map((path) => (
        <li key={path.join('-')}>
          {path.slice(1).map((n, i) => <Fragment key={n}>{i > 0 && ', '}{link(path[i])} waits on {link(n)}</Fragment>)}
        </li>
      ))}
    </ol>
  );
  return (
    <section>
      <p className={w.warnNote}>Nothing was changed. {paths.length} {paths.length === 1 ? 'cycle prevents' : 'cycles prevent'} sorting. Remove a named wait in each cycle to allow a sort.</p>
      {paths.length > 10 ? <details><summary>Show all {paths.length} cycles</summary>{list}</details> : list}
    </section>
  );
}
