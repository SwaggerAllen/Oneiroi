import { threadId } from '../shell/copy';
import { SpaceCopy } from './SpaceCopy';
import { WithCite } from '../shell/picker/CitePlus';
import { draftKey, useDrafts } from '../state/drafts';
import { useQuery } from '@tanstack/react-query';
import { api, RequestFailed, type HouseDoc as HouseDocument } from '../../api/client';
import { Markdown, UseCitations } from '../chat/Markdown';
import { AddDocument } from '../records/AddDocument';
import * as css from '../records/records.css';
import { Tree } from '../records/Tree';
import { ScrollArea } from '../shell/ScrollArea';
import { useWide } from '../shell/useWide';
import { useNav } from '../state/nav';
import { DocumentTasks, ThreadBar } from './DocumentScreen';
import { HOUSE } from './keys';
import { filesKey, HOUSE_SPACE, spaceApi, threadKeyIn, useWorkspaceLive, type Space } from './space';
import { meKey } from '../state/keys';
import { useAction } from '../state/useAction';
import { PUSHED_FALLBACK_MS } from '../live/notices';

/**
 * The house's Records (screen:next-house; the witness, 2026-11-16: "almost
 * identical to the residents records view, just pointed at a different
 * repo"): the same tree and page, over the household's repository
 * (seshat#76). A thread is one file, read whole. What a witness adds
 * goes in the folder named for them, human/<name>/ (seshat#81); the rest
 * is written in the threads and the charter.
 *
 * `space` and `nav` (seshat#118): a succession's workspace mounts the same
 * tree and page over its own repository, its own pages' paths, read only
 * here: C0's copies, its documents, WORKSPACE.md and C0 as frozen. Adding,
 * editing and the house queue's task lines are the house's.
 */
export function HouseRecords({ path, space = HOUSE_SPACE, nav }: { path: string; space?: Space; nav?: { push: (path: string) => void; back: () => void } }) {
  const shell = useNav();
  const push = nav?.push ?? shell.push;
  const back = nav?.back ?? shell.back;
  const wide = useWide();
  const house = space.kind === 'house';
  useWorkspaceLive(space);
  const reads = spaceApi(space);
  const tree = (
    <Tree
      residentId={house ? 'house' : `succession-${space.residentId}`}
      current={path}
      onOpen={push}
      onAdd={house ? () => push('new') : undefined}
      source={{ key: filesKey(space), load: reads.files }}
    />
  );
  const empty = <div className={css.emptyPage}>Choose a record from the tree.</div>;
  const page = path.startsWith('doc/') ? (
    house ? (
      <HouseDoc path={path.slice(4)} onBack={back} />
    ) : (
      <SpaceDoc path={path.slice(4)} onBack={back} space={space} />
    )
  ) : house && path === 'new' ? (
    <AddDocument residentId="house" house onAdded={(p) => push(`doc/${p}`)} onBack={back} />
  ) : wide ? (
    empty
  ) : (
    tree
  );
  return (
    <div className={css.tab}>
      <div className={css.treeColumn}>{tree}</div>
      <div className={css.page}>{page}</div>
    </div>
  );
}

/**
 * A record of a succession's workspace (seshat#118), read as its roster
 * reads it: C0's copies carry their provenance in their front matter, so
 * the page says whose record it is and from where, then its words.
 */
function SpaceDoc({ path, onBack, space }: { path: string; onBack: () => void; space: Space }) {
  const read = useQuery({
    queryKey: threadKeyIn(space, path),
    queryFn: () => spaceApi(space).read(path),
    // The author's session may settle use-citations after the document's write notice.
    refetchInterval: PUSHED_FALLBACK_MS,
    retry: (n, e) => n < 2 && !(e instanceof RequestFailed && e.status === 404),
  });
  const folder = path.includes('/') ? path.split('/')[0] : 'the workspace';
  const source = read.data ? /^source: (.+)$/m.exec(front(read.data.content))?.[1] : undefined;
  return (
    <ScrollArea label={path}>
      <div className={css.viewer}>
        <button type="button" className={css.back} onClick={onBack}>
          ‹ {folder}
        </button>
        <div className={css.meta}>{path}</div>
        {read.data && <div className={css.meta}>{read.data.commit && 'Showing ' + read.data.commit}<SpaceCopy space={space} header kind={path.startsWith('threads/') ? 'thread' : 'doc'} target={threadId(path)} pin={read.data.commit} /></div>}
        <h1 className={css.title}>{read.data?.title ?? path.split('/').pop()?.replace(/\.md$/, '')}</h1>
        {source && <p className={css.note}>A copy of {source}, promoted by her for C0.</p>}
        {read.isPending && <p className={css.note}>Reading…</p>}
        {read.error && <p className={css.note}>This record couldn't be read.</p>}
        {read.data && (
          <>
            <Markdown text={strip(read.data.content)} onCite={() => undefined} breaks={path.startsWith('threads/')} />
            <UseCitations citations={read.data.use_citations} />
          </>
        )}
      </div>
    </ScrollArea>
  );
}

function HouseDoc({ path, onBack }: { path: string; onBack: () => void }) {
  const read = useQuery({
    queryKey: threadKeyIn(HOUSE_SPACE, path),
    queryFn: () => api.householdRead(path),
    // The author's session may settle use-citations after the document's write notice.
    refetchInterval: PUSHED_FALLBACK_MS,
    retry: (n, e) => n < 2 && !(e instanceof RequestFailed && e.status === 404),
  });
  const space = HOUSE_SPACE;
  const folder = path.includes('/') ? path.split('/')[0] : 'the house';
  // Its citation, for the one document screen's task line and thread (sunna#91, seshat#109); a thread is its own.
  // The same read, under the same key, as the charter's naming of the house.
  const slug = useQuery({ queryKey: [...HOUSE, 'name'], queryFn: () => api.householdShelf(0) }).data?.slug;
  const citation = slug && !path.startsWith('threads/') ? `house/${slug}:doc/${path}` : null;
  return (
    <ScrollArea label={path}>
      <div className={css.viewer}>
        <button type="button" className={css.back} onClick={onBack}>
          ‹ {folder}
        </button>
        <div className={css.meta}>{path}</div>
        {read.data && <div className={css.meta}>{read.data.commit && 'Showing ' + read.data.commit}<SpaceCopy space={space} header kind={path.startsWith('threads/') ? 'thread' : 'doc'} target={threadId(path)} pin={read.data.commit} /></div>}
        {citation && <DocumentTasks citation={citation} />}
        <h1 className={css.title}>{read.data?.title ?? path.split('/').pop()?.replace(/\.md$/, '')}</h1>
        {read.isPending && <p className={css.note}>Reading…</p>}
        {read.error && <p className={css.note}>This record couldn't be read.</p>}
        {read.data?.sharing && <Sharing path={path} doc={read.data} />}
        {read.data && !read.data.sharing && (
          <>
            <Markdown text={strip(read.data.content)} onCite={() => undefined} breaks={path.startsWith('threads/')} />
            <UseCitations citations={read.data.use_citations} />
          </>
        )}
        {citation && <ThreadBar citation={citation} />}
      </div>
    </ScrollArea>
  );
}

/**
 * A house document's sharing (seshat#82): whose it is and its mode, and
 * for whoever may edit (its owner, or anyone while it is open) Edit in
 * place; its owner alone turns it open or back.
 */
function Sharing({ path, doc }: { path: string; doc: HouseDocument }) {
  const me = useQuery({ queryKey: meKey(), queryFn: api.me });
  // Editing is a draft (client#31): open while one is kept, so leaving and coming back finds it; saved or cancelled, it goes.
  const key = draftKey('house', 'edit', path);
  const draft = useDrafts((s) => s.drafts[key] ?? null);
  const put = useDrafts((s) => s.put);
  const setDraft = (text: string | null) => put(key, text);
  const sharing = doc.sharing!;
  const mine = !!me.data?.account_id && sharing.owner_id === me.data.account_id;
  const editable = mine || sharing.mode === 'open';
  const save = useAction([...HOUSE]);
  const saveIt = (edit: { content?: string; mode?: 'owner' | 'open' }) => void save.run(() => api.householdEdit(path, edit).then(() => setDraft(null)));
  const post = useAction([...HOUSE]);
  const who = sharing.owner_id === null ? 'No owner' : mine ? 'Yours' : sharing.owner ?? 'Its owner';
  const mode = sharing.mode === 'open' ? 'open: every member edits it' : 'only its owner edits it; the others reply with feedback';
  return (
    <>
      <p className={css.note}>
        {who} · {mode}
      </p>
      {draft === null ? (
        <>
          <Markdown text={strip(doc.content)} onCite={() => undefined} />
          <UseCitations citations={doc.use_citations} />
          {editable && (
            <div className={css.restore}>
              <button type="button" className={css.action} onClick={() => setDraft(strip(doc.content))}>
                Edit
              </button>
              {mine && (
                <button type="button" className={css.action} disabled={save.busy} onClick={() => saveIt({ mode: sharing.mode === 'open' ? 'owner' : 'open' })}>
                  {sharing.mode === 'open' ? 'Make it yours alone' : 'Open it to every member'}
                </button>
              )}
            </div>
          )}
        </>
      ) : (
        <>
          <WithCite value={draft} onChange={setDraft}>
            <textarea className={css.editor} value={draft} onChange={(e) => setDraft(e.target.value)} aria-label="The document" />
          </WithCite>
          <div className={css.restore}>
            <button type="button" className={css.action} disabled={!draft.trim() || save.busy} onClick={() => saveIt({ content: draft })}>
              Save
            </button>
            <button type="button" className={css.action} onClick={() => setDraft(null)}>
              Cancel
            </button>
          </div>
        </>
      )}
      {save.said && <p className={css.note}>{save.said.text}</p>}
      <p className={css.note}>
        {(doc.discussed ?? []).length === 0
          ? 'No document post on it yet: feedback on it goes in one.'
          : `Discussed in Chat: ${(doc.discussed ?? []).map((t) => `“${t.title}” (${t.replies === 1 ? '1 reply' : `${t.replies} replies`})`).join(', ')}.`}
      </p>
      <div className={css.restore}>
        <button type="button" className={css.action} disabled={post.busy} onClick={() => void post.run(() => api.householdPost({ doc: path, content: '' }).then(() => undefined))}>
          Start a document post on it
        </button>
      </div>
      {post.said && <p className={css.note}>{post.said.text}</p>}
    </>
  );
}

/** A document's front matter, the record's bookkeeping, or nothing. */
function front(text: string): string {
  return text.startsWith('---\n') ? (/^---\n([\s\S]*?)\n---/.exec(text)?.[1] ?? '') : '';
}

/** A document's front matter is the record's bookkeeping, not its words. */
function strip(text: string): string {
  return text.startsWith('---\n') ? text.replace(/^---\n[\s\S]*?\n---\n?/, '') : text;
}
