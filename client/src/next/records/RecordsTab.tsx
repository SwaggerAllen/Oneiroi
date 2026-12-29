import { Peek } from '../chat/Peek';
import { citationString, documentPath, type Citation } from '../chat/cite';
import { screenOf } from '../chat/citeKinds';
import { citationHref } from '../shell/paths';
import { useServerName } from '../shell/serverName';
import { useWide } from '../shell/useWide';
import { useSubject } from '../state/resident';
import { useNav } from '../state/nav';
import { AddDocument } from './AddDocument';
import { Editor } from './Editor';
import { FolderSettings } from './FolderSettings';
import { History } from './History';
import { ImportBook } from './ImportBook';
import { MemoryReportsPage, Readback } from './MemoryReports';
import { PasteConversation } from './PasteConversation';
import * as css from './records.css';
import { Nouns } from './Nouns';
import { Tree } from './Tree';
import { Viewer } from './Viewer';

/**
 * The Records tab: its stack's top says what shows (`doc/<path>`,
 * `history/<path>`, `edit/<path>`, `folder/<kind>`, `cite/<kind>/<ref>`,
 * `dir/<path>` (the tree with that folder opened, brain#90),
 * `new`, `paste`, `book`, `reports` (memory reports) and `reports/<n>`
 * (one read whole, seshat#134),
 * or the tree). On a wide screen
 * the tree stays beside the page; on a phone the page takes the screen
 * and Back pops the stack.
 */
export function RecordsTab({ residentId, path }: { residentId: string; path: string }) {
  const { push, back, go, open } = useNav();
  const subject = useSubject();
  const server = useServerName();
  const { slug } = subject;
  const wide = useWide();

  const openCite = (c: Citation) => {
    if (documentPath(c)) {
      const href = citationHref(screenOf(subject), { doc: citationString(c) }, server);
      if (href) open(href.slice(1));
    } else {
      push(`cite/${c.kind}/${c.ref}`);
    }
  };
  const tree = <Tree residentId={residentId} current={path} onOpen={push} onSettings={(k) => push(`folder/${k}`)} onAdd={() => push('new')} onPaste={() => push('paste')} onBook={() => push('book')} onReports={() => push('reports')} />;

  // On a wide screen the tree is already beside the page.
  const empty = <div className={css.emptyPage}>Choose a record from the tree.</div>;
  let page = wide ? empty : tree;
  let citation: Citation | null = null;
  if (path === 'nouns' || /^(doc|cite)\/(noun|observation|alias|portraits)\//.test(path)) {
    page = <Nouns residentId={residentId} target={path === 'nouns' ? '' : path.slice(path.indexOf('/') + 1)} onOpen={push} onBack={back} />;
  } else if (path.startsWith('doc/')) {
    page = <Viewer residentId={residentId} slug={slug} path={path.slice(4)} onCite={openCite} onOpen={push} onBack={back} onGone={() => go({ tab: 'records', path: '' })} />;
  } else if (path.startsWith('history/')) {
    page = <History residentId={residentId} path={path.slice(8)} onBack={back} />;
  } else if (path === 'new') {
    page = <AddDocument residentId={residentId} onAdded={(p) => push(`doc/${p}`)} onBack={back} />;
  } else if (path === 'paste') {
    page = <PasteConversation residentId={residentId} onAdded={(p) => push(`doc/${p}`)} onBack={back} />;
  } else if (path === 'book') {
    page = <ImportBook residentId={residentId} onImported={(p) => push(`doc/${p}`)} onBack={back} />;
  } else if (path === 'reports') {
    page = <MemoryReportsPage residentId={residentId} onOpen={push} onBack={back} />;
  } else if (/^reports\/\d+$/.test(path)) {
    page = <Readback key={path} residentId={residentId} n={Number(path.slice(8))} onOpen={push} onBack={back} />;
  } else if (path.startsWith('edit/')) {
    page = <Editor residentId={residentId} path={path.slice(5)} onDone={back} />;
  } else if (path.startsWith('folder/')) {
    page = <FolderSettings residentId={residentId} kind={path.slice(7)} onBack={back} />;
  } else if (path.startsWith('cite/')) {
    const [kind, ...rest] = path.slice(5).split('/');
    citation = { slug, kind, ref: rest.join('/') };
  }

  return (
    <div className={css.tab}>
      <div className={css.treeColumn}>{tree}</div>
      <div className={css.page}>{page}</div>
      {citation && <Peek residentId={residentId} citation={citation} onClose={back} onOpenFully={openCite} onCite={openCite} />}
    </div>
  );
}
