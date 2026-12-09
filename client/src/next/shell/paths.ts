import { placeHref, tabHref, type Base } from '../state/routes';
import { placeOf, withMd } from '../house/queueText';
import { workPath } from '../house/workRoutes';

/**
 * The repo paths an ask names, found so they can be links (brain#90; the
 * witness, 2026-11-13: "the queue clears faster when he can open what
 * he's reviewing"). A path has a folder and either ends in `/` (a folder)
 * or a file extension; a URL, a fraction or "and/or" is not one.
 */
const PATH = /(?<![\w/.:@-])((?:[A-Za-z0-9_][A-Za-z0-9_.-]*\/)+(?:[A-Za-z0-9_][A-Za-z0-9_.-]*\.(?:md|markdown|txt|json|ya?ml|html|css|exs?|tsx?|jsx?|csv))?)(?![\w/])/g;

export type Piece = { text: string } | { path: string; href: string; external?: boolean };

// A web address (brain#90, Lily's word of 2026-11-13: a file outside her
// tree, such as a test in Oneiroi's own repository, is asked about by its
// GitHub URL). Trailing punctuation is the sentence's, not the URL's.
const URL_RE = /https?:\/\/[^\s<>"]+[^\s<>".,;:!?)\]]/g;

/**
 * Where a path opens: a file in Records' viewer, a folder in Records' tree
 * with it opened, in the workspace shown; from Work, which has no Records,
 * the old address, which opens the last resident's (client#30).
 */
export function hrefOf(path: string, base: Base | null = null): string {
  return path.endsWith('/') ? tabHref(base, { tab: 'records', path: `dir/${path.slice(0, -1)}` }) : tabHref(base, { tab: 'records', path: `doc/${path}` });
}

/** The text cut into plain runs, web addresses and repo paths; a "path" with no extension that doesn't end in `/` stays text. */
export function pieces(text: string, base: Base | null = null): Piece[] {
  const out: Piece[] = [];
  let at = 0;
  for (const m of text.matchAll(URL_RE)) {
    const start = m.index ?? 0;
    if (start > at) out.push(...repoPaths(text.slice(at, start), base));
    out.push({ path: m[0], href: m[0], external: true });
    at = start + m[0].length;
  }
  if (at < text.length) out.push(...repoPaths(text.slice(at), base));
  return out;
}

function repoPaths(text: string, base: Base | null): Piece[] {
  const out: Piece[] = [];
  let last = 0;
  for (const m of text.matchAll(PATH)) {
    const path = m[1];
    const isFolder = path.endsWith('/');
    const isFile = /\.[A-Za-z]+$/.test(path);
    if (!isFolder && !isFile) continue;
    const at = m.index ?? 0;
    if (at > last) out.push({ text: text.slice(last, at) });
    out.push({ path, href: hrefOf(path, base) });
    last = at + path.length;
  }
  if (last < text.length) out.push({ text: text.slice(last) });
  return out;
}

/**
 * The screen a citation is shown on (client#37): a Work screen, or a
 * workspace's, a resident's or the house's.
 */
export type ScreenKind = { kind: 'work' } | { kind: 'resident'; slug: string } | { kind: 'house' };

/** What is cited: a task, an activity of one, or a document by its citation (`lily:design/x.md`, `house/<house>:doc/<path>`). */
export type Cited = { task: number; act?: string } | { doc: string };

/**
 * Where a citation links, by the screen showing it (client#37): a task
 * or an activity always to its Work address; a document on a Work screen
 * to Work's version (`#/work/doc/<citation>`), on a workspace's screen to
 * that workspace's records (`#/r/<slug>/records/doc/<path>`,
 * `#/house/records/doc/<path>`). A house document shown on a resident's
 * screen has no version of hers, so it links to the house's; another
 * resident's to hers. Content shown from elsewhere links by the screen
 * showing it, never by where it came from. Null for a citation naming no
 * document.
 */
export function citationHref(screen: ScreenKind, cited: Cited): string | null {
  if ('task' in cited) return placeHref({ at: 'work', path: cited.act ? workPath.activity(cited.task, cited.act) : workPath.task(cited.task) });
  const place = placeOf(cited.doc);
  if (!place) return null;
  if (screen.kind === 'work') return placeHref({ at: 'work', path: workPath.doc(cited.doc) });
  if (place.house) return placeHref({ at: 'house', tab: 'records', path: `doc/${place.path}` });
  return placeHref({ at: 'resident', slug: place.slug, tab: 'records', path: `doc/${withMd(place.path)}` });
}
