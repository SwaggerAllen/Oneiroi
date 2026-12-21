import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import type { LibraryDocument, LibraryIndex } from '../../api/types';
import { ScrollArea } from '../shell/ScrollArea';
import { ToolUse } from './ToolUse';
import { leaf, nest, type Nest } from './nest';
import { folderKey, ORDERS, saveOrder, savedOrder, shownDate, sortDocs, type RecordsOrder } from './sort';
import * as css from './records.css';
import { recordsKey } from './keys';
import { LoadFailed } from '../ui/parts';

/**
 * The folder tree (ui-structures.md D): each top-level folder is a kind,
 * marked hers or the witness's and whether it waits on him; its settings
 * open from the gear. The database-backed folders join once their
 * readable copies exist (records-in-repo.md). Given a `source`, it lists
 * another repository the same way (the house's, screen:next-house), with
 * no folder settings.
 */
export function Tree({
  residentId,
  current,
  onOpen,
  onSettings,
  onAdd,
  onPaste,
  onBook,
  onReports,
  source,
}: {
  residentId: string;
  current: string;
  onOpen: (path: string) => void;
  onSettings?: (kind: string) => void;
  onAdd?: () => void;
  onPaste?: () => void;
  onBook?: () => void;
  /** Memory reports (seshat#134): the filings, his corrections of hers, the notices. */
  onReports?: () => void;
  source?: { key: readonly unknown[]; load: () => Promise<LibraryIndex> };
}) {
  const library = useQuery({ queryKey: source?.key ?? recordsKey(residentId, 'library'), queryFn: source?.load ?? (() => api.library(residentId)) });
  const kinds = useQuery({ queryKey: recordsKey(residentId, 'kinds'), queryFn: () => api.kinds(residentId), enabled: !source });
  const [open, setOpen] = useState<Record<string, boolean>>({});
  // Last written first, unless this device chose otherwise (the witness, 2026-11-11).
  const [order, setOrder] = useState<RecordsOrder>(savedOrder);

  const byKind = new Map<string, LibraryDocument[]>();
  for (const d of library.data?.documents ?? []) byKind.set(d.kind, [...(byKind.get(d.kind) ?? []), d]);
  const entries = new Map((kinds.data?.kinds ?? []).map((k) => [k.kind, k]));
  const waits = new Set((kinds.data?.proposals ?? []).filter((p) => p.agree === null && p.proposed_by === 'resident').map((p) => p.kind));
  const listed = (library.data?.kinds ?? []).filter((k) => (byKind.get(k.kind)?.length ?? 0) > 0 || entries.get(k.kind)?.own);
  const label = (k: { kind: string; label?: string | null }) => k.label || k.kind;
  // Folders follow the files: under a date order, the folder holding the
  // latest (or earliest) change comes first; by name, alphabetically.
  const shelf =
    order === 'name'
      ? listed.slice().sort((a, b) => label(a).localeCompare(label(b)))
      : listed.slice().sort((a, b) => {
          const ka = folderKey(byKind.get(a.kind) ?? [], order);
          const kb = folderKey(byKind.get(b.kind) ?? [], order);
          return (order === 'updated-oldest' ? ka - kb : kb - ka) || label(a).localeCompare(label(b));
        });

  return (
    <ScrollArea label="Records">
      <div className={css.pad}>
        <div className={css.orderRow}>
          <h2 className={css.heading} style={{ margin: 0 }}>
            FOLDERS · KINDS
          </h2>
          <select
            className={css.order}
            value={order}
            aria-label="Sort"
            onChange={(e) => {
              const next = e.target.value as RecordsOrder;
              setOrder(next);
              saveOrder(next);
            }}
          >
            {ORDERS.map((o) => (
              <option key={o.id} value={o.id}>
                {o.label}
              </option>
            ))}
          </select>
        </div>
        {onAdd && (
          <button type="button" className={css.folder} onClick={onAdd}>
            <span className={css.folderName}>+ Add a document of yours</span>
          </button>
        )}
        {onPaste && (
          <button type="button" className={css.folder} onClick={onPaste}>
            <span className={css.folderName}>+ Paste a conversation</span>
          </button>
        )}
        {onBook && (
          <button type="button" className={css.folder} onClick={onBook}>
            <span className={css.folderName}>+ Import a book</span>
          </button>
        )}
        {!source && <button type="button" className={css.folder} onClick={() => onOpen('nouns')}><span className={css.folderName}>Noun documents</span></button>}
        {onReports && (
          <button type="button" className={css.folder} onClick={onReports}>
            <span className={css.folderName}>Memory reports</span>
          </button>
        )}
        {(!source || residentId === 'house') && (
          <ToolUse key={residentId} audience={source ? 'household' : { resident: residentId }} />
        )}
        {library.isPending && <p className={css.note}>Reading the shelves…</p>}
        {library.isError && (
          <LoadFailed what="The records" error={library.error} onReload={() => library.refetch()} stale={!!library.data} className={css.note} buttonClassName={css.quiet} />
        )}
        {shelf.map((k) => {
          const docs = sortDocs(byKind.get(k.kind) ?? [], order);
          const entry = entries.get(k.kind);
          // A document open, or a folder linked to (`dir/<path>`, brain#90), opens its kind.
          const dir = current.startsWith('dir/') ? current.slice(4).replace(/\/?$/, '/') : null;
          const isOpen = open[k.kind] ?? docs.some((d) => current === `doc/${d.path}` || (dir !== null && d.path.startsWith(dir)));
          const hers = entry?.created_by === 'resident';
          return (
            <div key={k.kind}>
              <div style={{ display: 'flex', alignItems: 'center' }}>
                <button
                  type="button"
                  className={css.folder}
                  data-hers={hers}
                  aria-expanded={isOpen}
                  onClick={() => setOpen((o) => ({ ...o, [k.kind]: !isOpen }))}
                >
                  <span aria-hidden>{isOpen ? '▾' : '▸'}</span>
                  <span className={css.folderName}>{k.label || k.kind}</span>
                  {waits.has(k.kind) && <span className={css.badgeWaits}>WAITS</span>}
                  <span className={hers ? css.badgeHers : css.badge}>
                    {hers ? 'HERS · ' : ''}
                    {docs.length}
                  </span>
                </button>
                {onSettings && (
                  <button type="button" className={css.settings} aria-label={`${k.label || k.kind} folder settings`} onClick={() => onSettings(k.kind)}>
                    ⚙
                  </button>
                )}
              </div>
              {isOpen && (
                <Level
                  node={nest(docs, order)}
                  depth={0}
                  scope={k.kind}
                  current={current}
                  order={order}
                  open={open}
                  setOpen={setOpen}
                  onOpen={onOpen}
                />
              )}
            </div>
          );
        })}
        {(library.data?.unadopted.length ?? 0) > 0 && (
          <p className={css.note}>{library.data?.unadopted.length} file(s) not yet on a shelf.</p>
        )}
      </div>
    </ScrollArea>
  );
}

/**
 * One level of a kind's folder (the witness, 2026-11-12): its subfolders,
 * each collapsible and closed unless it holds the open document, then its
 * files. A research pass, a correspondent's thread or a wiki's pages each
 * fold into one row.
 */
function Level({
  node,
  depth,
  scope,
  current,
  order,
  open,
  setOpen,
  onOpen,
}: {
  node: Nest;
  depth: number;
  scope: string;
  current: string;
  order: RecordsOrder;
  open: Record<string, boolean>;
  setOpen: (f: (o: Record<string, boolean>) => Record<string, boolean>) => void;
  onOpen: (path: string) => void;
}) {
  const indent = 40 + depth * 16;
  return (
    <>
      {node.folders.map((f) => {
        const key = `${scope}/${f.path}`;
        const top = f.all[0]?.path.split('/')[0] ?? '';
        const linked = current.startsWith('dir/') && `${current.slice(4).replace(/\/$/, '')}/`.startsWith(`${top}/${f.path}/`);
        const isOpen = open[key] ?? (linked || f.all.some((d) => current === `doc/${d.path}`));
        return (
          <div key={key}>
            <button
              type="button"
              className={css.subfolder}
              style={{ paddingLeft: indent }}
              aria-expanded={isOpen}
              onClick={() => setOpen((o) => ({ ...o, [key]: !isOpen }))}
            >
              <span aria-hidden>{isOpen ? '▾' : '▸'}</span>
              <span className={css.fileName}>{f.name}/</span>
              <span className={css.badge}>{f.all.length}</span>
            </button>
            {isOpen && <Level node={f} depth={depth + 1} scope={scope} current={current} order={order} open={open} setOpen={setOpen} onOpen={onOpen} />}
          </div>
        );
      })}
      {node.files.map((d) => (
        <button
          key={d.path}
          type="button"
          className={css.file}
          style={{ paddingLeft: indent }}
          aria-current={current === `doc/${d.path}` ? 'page' : undefined}
          onClick={() => onOpen(`doc/${d.path}`)}
        >
          <span className={css.fileName}>{leaf(d)}</span>
          {shownDate(d, order) && <span className={css.fileDate}>{shownDate(d, order)}</span>}
        </button>
      ))}
    </>
  );
}
