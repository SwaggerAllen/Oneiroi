// Citations as chat shows them (client#38): every citation the grammar
// reads (`shell/citation.ts`, the server's Oneiroi.Ref.Grammar held to
// the shared table) becomes a chip. Her own, `<slug>:<kind>/<ref>`, opens
// her peek; a house's, a succession's, a housemate's, a server-qualified
// one and code's are chips beside hers, each linking where the app has a
// route (`shell/paths.ts`). A record kind names a record; a document
// kind names the document `<kind>/<ref>`. A kind the grammar doesn't
// know, and anything in code or an address, stays plain text. They
// become markdown links on a private scheme before rendering, so the
// renderer stays stock.

import { codeRanges, RECORD_KINDS as KINDS, STORED, documentPath as fileOf, isResidentRecord, matches, parse, type Occurrence, type Table } from '../shell/citation';

export const RECORD_KINDS: ReadonlySet<string> = new Set(KINDS);

/** Her own citation, as her peek and Records open it: the transcript's ref its session and turn. */
export interface Citation {
  slug: string;
  kind: string;
  ref: string;
  pin?: string;
  anchor?: string;
}

export const CITE_SCHEME = 'cite:';

/**
 * Wraps every citation outside code spans, fences and addresses as
 * `[label](cite:<as written>)`: her own labelled `<kind>/<ref>…` as
 * before, every other as written.
 */
export function linkCitations(text: string, slug: string, kinds: Table): string {
  let out = '';
  let last = 0;
  for (const m of citationMatches(text, kinds)) {
    out += `${text.slice(last, m.at)}[${citationLabel(m, slug)}](${CITE_SCHEME}${m.string})`;
    last = m.end;
  }
  return out + text.slice(last);
}

export function* citationMatches(text: string, kinds: Table) {
  const code = codeRanges(text);
  for (const m of matches(text, kinds)) {
    // The grammar reads a code host's address even in code (as the server's does); code stays as written here.
    if (code.some(([from, to]) => m.at >= from && m.at < to)) continue;
    // An address already a link's destination, or an autolink's, stays the link it is.
    if (m.spelling === 'address' && /(?:\(|<|\]:\s*)$/.test(text.slice(Math.max(0, m.at - 8), m.at))) continue;
    yield m;
  }
}

export const citationLabel = (o: Pick<Occurrence, 'form' | 'scope' | 'server' | 'string'>, slug: string): string =>
  isOwn(o, slug) ? o.string.slice(o.string.indexOf(':') + 1) : o.string;

/** Whether an occurrence is her own short citation: her slug, no server named. */
export const isOwn = (o: Pick<Occurrence, 'form' | 'scope' | 'server'>, slug: string) => !!slug && o.form === 'resident' && o.scope === slug && o.server === null;

/** A chip's citation, read back from its href (the grammar already read it in its text). */
export function readCite(href: string): Occurrence | null {
  return href.startsWith(CITE_SCHEME) ? parse(href.slice(CITE_SCHEME.length), STORED) : null;
}

/** A resident's short citation from a chip's href, as the peek opens it (`isOwn` says whether it is hers); null for any other. */
export function parseCite(href: string): Citation | null {
  const o = readCite(href);
  return o && o.form === 'resident' && o.server === null && o.scope ? toCitation(o) : null;
}

export function toCitation(o: Pick<Occurrence, 'scope' | 'kind' | 'ref' | 'identity' | 'pin' | 'anchor'>): Citation {
  const ref = o.kind === 'transcript' ? (o.identity ?? o.ref) : o.ref;
  return { slug: o.scope ?? '', kind: o.kind, ref, ...(o.pin ? { pin: o.pin } : {}), ...(o.anchor ? { anchor: o.anchor } : {}) };
}

/** The document a shelf citation names, or null for a record kind. */
export function documentPath(c: Pick<Citation, 'kind' | 'ref'>): string | null {
  return isResidentRecord(c) ? null : fileOf(c.kind, c.ref);
}

/** The citation targets a document is cited by: with and without `.md`. */
export function targetsFor(slug: string, path: string): string[] {
  const [first, ...rest] = path.split('/');
  const kind = rest.length ? first : 'root';
  const ref = rest.length ? rest.join('/') : path;
  const bare = ref.replace(/\.md$/, '');
  return [...new Set([`${slug}:${kind}/${ref}`, `${slug}:${kind}/${bare}`])];
}

/** Her citation as a string again, pin and anchor kept: what the server follows. */
export const citationString = (c: Citation) => `${c.slug}:${c.kind}/${c.ref}${c.pin ? `@${c.pin}` : ''}${c.anchor ? `#${c.anchor}` : ''}`;
