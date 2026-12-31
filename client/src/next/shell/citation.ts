// The citation grammar (apsu#63, #64, #65; client#38): a port of the
// server's Oneiroi.Ref.Grammar, held to the same shared table
// (test/fixtures/ref/grammar.json and corpus.json). One shape for every
// citation, `<scope>[@<server>]:<kind>/<ref>[@<pin>][#<anchor>]`, read by
// its characters and the kinds table alone: nothing here asks whether a
// resident, a house, a row or a file exists. Every client parser of a
// citation (chat's chips, the queue's, the succession's places, the
// citation links) reads it here and keeps no pattern of its own.

/** The grammar's version: a kind added in code changes it. */
export const GRAMMAR_VERSION = 6;

/** The record kinds (rows, not documents) a resident's citation names: the server's `Oneiroi.Ref.Kinds.citable/0`. */
export const RECORD_KINDS: readonly string[] = ['bookmark', 'position', 'prediction', 'date', 'figure', 'transcript', 'habit', 'seed', 'noun', 'alias', 'observation', 'statement', 'candidate', 'soul', 'commitment', 'web', 'doc', 'letter', 'self_letter', 'message', 'reply_draft'];

/** A queue's targets after `house/` or `succession/` (sunna#223). */
export const QUEUE_KINDS: readonly string[] = ['task', 'step', 'question'];

/** The kinds a house's or a succession's citation takes: its shelf's, then its queue's. */
export const HOUSE_KINDS: readonly string[] = ['thread', 'doc', ...QUEUE_KINDS];

/** The kinds a code repository's citation takes. */
export const CODE_KINDS: readonly string[] = ['pr', 'file', 'decision', 'section'];

// A record whose ref is one number (apsu#70, #71).
const NUMBERED_RECORDS = ['letter', 'self_letter', 'message', 'reply_draft'];

const EXACT: Record<string, RegExp> = {
  letter: /^[1-9][0-9]*$/,
  self_letter: /^[1-9][0-9]*$/,
  task: /^[1-9][0-9]*$/,
  step: /^[1-9][0-9]*\.[1-9][0-9]*$/,
  question: /^[1-9][0-9]*\.[1-9][0-9]*\/q[1-9][0-9]*$/,
  decision: /^[a-z0-9][a-z0-9_-]*(?:\/[a-z0-9][a-z0-9_.-]*)*\/[1-9][0-9]*$/,
  message: /^[1-9][0-9]*$/,
  reply_draft: /^[1-9][0-9]*$/,
  // A section (apsu#71): a document's path, then a heading's number.
  section: /^[A-Za-z0-9_-][A-Za-z0-9_.-]*(?:\/[A-Za-z0-9_.-]+)*\/(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*))*$/,
  // A thread whole, or one reply of it (apsu#71): an id holds no `/`.
  thread: /^[A-Za-z0-9_.:-]+(?:\/[1-9][0-9]*)?$/,
};

/** Whether `ref` is an exact ref of `kind` (apsu#70): a malformed one is never read as its nearest valid ref. A kind with no rule takes any. */
export const exactRef = (kind: string, ref: string): boolean => (EXACT[kind] ? EXACT[kind].test(ref) : true);

/** The document kinds whose file sits at the repository's root. */
export const ROOT_KINDS: readonly string[] = ['keepsake', 'root', 'goals'];

// Outside sources take a pin (seshat#151); every other record kind is a
// record, and a pin on it is malformed (apsu#63).
export const PINNABLE_RECORDS = ['web', 'doc'];

const TRAILING: Record<string, 'reply' | 'folder'> = { thread: 'reply', folder: 'folder' };
export const RULE_KINDS = [...Object.keys(EXACT), ...Object.keys(TRAILING), ...PINNABLE_RECORDS, 'transcript'];

/**
 * The decision documents a short form names (apsu#70): the server's
 * `Oneiroi.Ref.Grammar.decision_documents/0`, the build's table of
 * `systems/` and `screens/` documents, held to the shared table.
 */
export const DECISION_DOCUMENTS: readonly string[] = ['screens/audits', 'screens/chat', 'screens/creation-flow', 'screens/inbox', 'screens/judgement', 'screens/kinds', 'screens/ledger', 'screens/library', 'screens/memory', 'screens/more', 'screens/next-bell-settings', 'screens/next-chat', 'screens/next-hour', 'screens/next-house', 'screens/next-mail', 'screens/next-onboarding', 'screens/next-operator', 'screens/next-records', 'screens/next-settings', 'screens/next-shell', 'screens/next-soul', 'screens/next-succession', 'screens/next-time', 'screens/predictions', 'screens/project-reviews', 'screens/regression', 'screens/revisions', 'screens/schedule', 'screens/settings-agreement', 'screens/settings-identity', 'screens/status', 'screens/subscriptions', 'screens/tags', 'screens/transcripts', 'systems/agathos-daimon', 'systems/apsu', 'systems/brain', 'systems/client', 'systems/daedalus', 'systems/dioscuri', 'systems/enki', 'systems/ethos', 'systems/eunomia', 'systems/gaia', 'systems/glitnir', 'systems/huginn-muninn', 'systems/janus', 'systems/kumbukumbu', 'systems/kvasir', 'systems/nisaba', 'systems/proteus', 'systems/seshat', 'systems/sima-qian', 'systems/sunna', 'systems/truss', 'systems/xenia'];

/**
 * The kinds the grammar knows for a slug: the record kinds, and the
 * document kinds (the library's and her own). `documents: 'any'` is for
 * a citation the server has already read and stored (a queue's artifact,
 * a C0 item, a chip's own href): any kind word that is no record kind is
 * read as a document's. Prose is never read with it.
 */
export interface Table {
  records: ReadonlySet<string>;
  documents: ReadonlySet<string> | 'any';
  version: number;
}

/** The table for a slug's kinds: the record kinds and the document kinds, records taking precedence. */
export function table(records: Iterable<string>, documents: Iterable<string> | 'any'): Table {
  const r = new Set(records);
  return { records: r, documents: documents === 'any' ? 'any' : new Set([...documents].filter((k) => !r.has(k))), version: GRAMMAR_VERSION };
}

export function isResidentRecord({ kind, ref }: Pick<Occurrence, 'kind' | 'ref'>): boolean {
  return STORED.records.has(kind) || isThreadReply(kind, ref);
}

const isThreadReply = (kind: string, ref: string): boolean => kind === 'thread' && ref.includes('/');

/** A stored citation's table: the record kinds, and any other kind word read as a document's. Never for prose. */
export const STORED: Table = table(RECORD_KINDS, 'any');

export type Form = 'resident' | 'house' | 'succession' | 'code';
export const SPELLINGS = ['short', 'canonical', 'turn_anchor', 'sequence', 'legacy', 'full', 'address', 'short_decision', 'short_section', 'short_task'] as const;
export type Spelling = typeof SPELLINGS[number];

/** One occurrence: a distinct as-written string, with its parts and its count. */
export interface Occurrence {
  string: string;
  form: Form;
  /** The scope without its server; null for a legacy pull request whose repository was not named. */
  scope: string | null;
  server: string | null;
  kind: string;
  ref: string;
  pin: string | null;
  anchor: string | null;
  identity: string | null;
  spelling: Spelling;
  malformed: string | null;
  count: number;
  at: number;
  /** The string as written without its pin (`@` and all, a malformed one too). */
  bare: string;
}

export interface Options {
  /** The repository the legacy `github:pr/<n>` names, `owner/name` (BRAIN_PULLS_REPO, sunna#212). */
  pullsRepo?: string | null;
  /** The house a task's short form `T<n>` names (apsu#92); without it the reader's own, at resolution. */
  house?: string | null;
}

const BOUNDARY = '(?<![A-Za-z0-9\\/.:@_-])';
const SLUG = '[a-z][a-z0-9-]*';
const HOUSE = 'house\\/[a-z][a-z0-9-]{1,39}';
const SUCCESSION = 'succession\\/[a-z][a-z0-9-]*-[0-9]+';
const CODE = 'github\\/[A-Za-z0-9_.-]+\\/[A-Za-z0-9_.-]+';
const SERVER = '[a-z0-9-]+(?:\\.[a-z0-9-]+)+';
const REF = '[A-Za-z0-9_-](?:[A-Za-z0-9_.\\/:-]*[A-Za-z0-9_-])?';
const ANCHOR = '[A-Za-z0-9_-](?:[A-Za-z0-9_.:-]*[A-Za-z0-9_-])?';

const CITATION = new RegExp(
  `${BOUNDARY}(?<scope>${CODE}|${HOUSE}|${SUCCESSION}|${SLUG})(?:@(?<server>${SERVER}))?:(?<kind>[a-z][a-z0-9_-]*)\\/(?<ref>${REF})(?<pin>@[A-Za-z0-9]*)?(?:#(?<anchor>${ANCHOR}))?`,
  'g',
);
const ADDRESS = /(?<![A-Za-z0-9])(?:[a-zA-Z][a-zA-Z0-9+.-]*:\/\/|mailto:)\S+/g;
const PULL_ADDRESS = /^https:\/\/github\.com\/([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+)\/pull\/(\d+)\/?/;
const BLOB_ADDRESS = /^https:\/\/github\.com\/([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+)\/blob\/([0-9a-f]{7,40})\/([A-Za-z0-9_./-]*[A-Za-z0-9_-])(?:#(L\d+(?:-L\d+)?))?/;
const COMMIT = /^[0-9a-f]{7,40}$/;
// A decision's short form, `<name>#<n>` (apsu#70), with `system:` or `screen:` before a name that is both,
// and a subsystem's, `<system>/<subsystem>#<n>` (apsu#91).
const SHORT = /(?<![A-Za-z0-9_/.:#&@-])(?:(system|screen):)?([a-z][a-z0-9-]*[a-z0-9])(?:\/([a-z](?:[a-z0-9_-]*[a-z0-9])?))?#([1-9][0-9]*)(?![A-Za-z0-9_])/g;
// A house task's short form, `T<n>` standing alone (apsu#92).
const SHORT_TASK = /(?<![A-Za-z0-9_/.:#&@-])T([1-9][0-9]*)(?![A-Za-z0-9_/@-]|[.:][A-Za-z0-9])/g;
// A bare number where one citation is expected (apsu#92).
const BARE_NUMBER = /^#[0-9]+$/;
// The spec's section short form, `spec §<n>` (apsu#71): the docs check's own pattern.
const SPEC_SECTION = /\bspec\s+§\s?(\d+(?:\.\d+)*)/g;
const SPEC_DOCUMENT = 'design/oneiroi-spec';
const DIGITS = /^\d+$/;
const SERVER_SHAPE = new RegExp(`^${SERVER}$`);
const SPAN = /(`+)(?:(?!\1).|\n)+?\1/gs;
const FENCE_LINE = /^[ ]{0,3}(`{3,}|~{3,})[^\n]*$/gm;

/** Whether `text` is a server's spelling: lowercase labels of letters, digits and `-`, at least two, joined by `.` (apsu#64). */
export const isServer = (text: unknown): boolean => typeof text === 'string' && SERVER_SHAPE.test(text);

type Parts = { scope: string; server: string | null; kind: string; ref: string; pin: string | null; anchor: string | null };
type Found = Omit<Occurrence, 'string' | 'count' | 'at' | 'bare'>;

/** Every match in `text`, each where it stands, before the occurrences are grouped. */
function scan(text: string, t: Table, opts: Options): Omit<Occurrence, 'count'>[] {
  const excluded = exclusions(text);
  const out: Omit<Occurrence, 'count'>[] = [];
  const taken: [number, number][] = [...excluded];
  for (const m of text.matchAll(CITATION)) {
    const at = m.index ?? 0;
    taken.push([at, at + m[0].length]);
    if (inside(at, excluded)) continue;
    const g = m.groups ?? {};
    const parts: Parts = { scope: g.scope, server: g.server || null, kind: g.kind, ref: g.ref, pin: g.pin || null, anchor: g.anchor || null };
    const found = read(formOf(parts.scope), parts, t, opts);
    if (!found) continue;
    const bare = `${parts.scope}${parts.server ? `@${parts.server}` : ''}:${parts.kind}/${parts.ref}${parts.anchor ? `#${parts.anchor}` : ''}`;
    const end = at + m[0].length;
    if (text[end] === '/') {
      if (TRAILING[found.kind] === 'reply') {
        // A thread reply with a trailing slash is malformed (apsu#71).
        const string = `${m[0]}/`;
        out.push({ ...found, ref: `${found.ref}/`, identity: `${found.ref}/`, pin: null, malformed: 'malformed ref', string, at, bare: string });
        continue;
      }
      if (TRAILING[found.kind] === 'folder') {
        // A folder's closing slash belongs to its path, before the pin (seshat/citations#5).
        const raw = /^@[A-Za-z0-9]*/.exec(text.slice(end + 1))?.[0] ?? null;
        const [pin, malformed] = pinOf(raw);
        const ref = `${found.ref}/`;
        out.push({ ...found, ref, spelling: serverSpelling(parts), identity: `folder/${ref}`, pin, malformed: found.malformed ?? malformed,
          string: `${m[0]}/${raw ?? ''}`, at, bare: `${bare}/` });
        continue;
      }
    }
    out.push({ ...found, string: m[0], at, bare });
  }
  return [...out, ...addresses(text, codeRanges(text)), ...shorts(text, taken, opts), ...sections(text, taken, opts), ...tasks(text, taken, opts)].sort((a, b) => a.at - b.at);
}

// ---- a house task's short form (apsu#92) ----

// `T<n>` outside code, addresses and the citations already read: task
// `<n>` of the house `opts.house` names, or of the reader's own (scope
// null), stored as written.
function tasks(text: string, taken: [number, number][], opts: Options): Omit<Occurrence, 'count'>[] {
  const house = opts.house || null;
  const out: Omit<Occurrence, 'count'>[] = [];
  for (const m of text.matchAll(SHORT_TASK)) {
    const at = m.index ?? 0;
    if (inside(at, taken)) continue;
    out.push({
      string: m[0],
      bare: m[0],
      at,
      form: 'house',
      scope: house && `house/${house}`,
      server: null,
      kind: 'task',
      ref: m[1],
      pin: null,
      anchor: null,
      identity: m[1],
      spelling: 'short_task',
      malformed: null,
    });
  }
  return out;
}

/**
 * Where one citation is expected, a bare `#<n>` is refused as ambiguous,
 * never guessed (apsu#92): the refusal's words, naming the forms to write
 * instead; null for anything else. The server's `Grammar.ambiguous_number/1`.
 */
export function ambiguousNumber(text: unknown): string | null {
  if (typeof text !== 'string') return null;
  const trimmed = text.trim();
  if (!BARE_NUMBER.test(trimmed)) return null;
  const n = trimmed.slice(1);
  return `${trimmed} is ambiguous: a bare number names nothing on its own. Write T${n} for a house task, PR #${n} for a pull request, letter #${n} for a letter, or <system>#${n} for a decision (sunna#${n})`;
}

// ---- the spec's section short form (apsu#71) ----

// `spec §<n>` outside code, addresses and the citations already read: a
// section of the platform repository's spec, stored as written.
function sections(text: string, taken: [number, number][], opts: Options): Omit<Occurrence, 'count'>[] {
  const repo = opts.pullsRepo || null;
  const out: Omit<Occurrence, 'count'>[] = [];
  for (const m of text.matchAll(SPEC_SECTION)) {
    const at = m.index ?? 0;
    if (inside(at, taken)) continue;
    const ref = `${SPEC_DOCUMENT}/${m[1]}`;
    out.push({
      string: m[0],
      bare: m[0],
      at,
      form: 'code',
      scope: repo && `github/${repo}`,
      server: null,
      kind: 'section',
      ref,
      pin: null,
      anchor: null,
      identity: repo && `${repo}/${ref}`,
      spelling: 'short_section',
      malformed: null,
    });
  }
  return out;
}

// ---- a decision's short form (apsu#70) ----

// `<name>#<n>` where the name is a decision document's, outside code,
// addresses and the citations already read: the platform's repository
// (`pullsRepo`), stored as written.
function shorts(text: string, taken: [number, number][], opts: Options): Omit<Occurrence, 'count'>[] {
  const repo = opts.pullsRepo || null;
  const out: Omit<Occurrence, 'count'>[] = [];
  for (const m of text.matchAll(SHORT)) {
    const at = m.index ?? 0;
    if (inside(at, taken)) continue;
    const dir = shortDir(m[1] ?? '', m[2], m[3] ?? '');
    if (!dir) continue;
    const ref = `${dir}/${m[2]}/${m[3] ? `${m[3]}/` : ''}${m[4]}`;
    out.push({
      string: m[0],
      bare: m[0],
      at,
      form: 'code',
      scope: repo && `github/${repo}`,
      server: null,
      kind: 'decision',
      ref,
      pin: null,
      anchor: null,
      identity: repo && `${repo}/${ref}`,
      spelling: 'short_decision',
      malformed: null,
    });
  }
  return out;
}

// Which document a short form names: its prefix's, or the one directory
// holding the name; a name both hold, unprefixed, is plain text.
function shortDir(prefix: string, name: string, sub: string): string | null {
  // A subsystem's decision (apsu#91) is its system's, whatever the subsystem.
  // Unprefixed: `system:<name>/<sub>#<n>` is a resident's citation's shape.
  if (sub !== '') return prefix === '' && DECISION_DOCUMENTS.includes(`systems/${name}`) ? 'systems' : null;
  if (prefix === 'system') return DECISION_DOCUMENTS.includes(`systems/${name}`) ? 'systems' : null;
  if (prefix === 'screen') return DECISION_DOCUMENTS.includes(`screens/${name}`) ? 'screens' : null;
  const dirs = DECISION_DOCUMENTS.filter((d) => d.endsWith(`/${name}`) && d.split('/').length === 2).map((d) => d.split('/')[0]);
  return dirs.length === 1 ? dirs[0] : null;
}

/**
 * Every occurrence in `text`, in order of first appearance, each distinct
 * string once with its count. `opts.pullsRepo` names the repository of the
 * legacy `github:pr/<n>`; without it that form's scope and identity are null.
 */
export function occurrences(text: string, t: Table, opts: Options = {}): Occurrence[] {
  const by = new Map<string, Occurrence>();
  for (const o of scan(text, t, opts)) {
    const seen = by.get(o.string);
    if (seen) seen.count += 1;
    else by.set(o.string, { ...o, count: 1 });
  }
  return [...by.values()];
}

/** Every match where it stands, `at` its offset and `end` past it: for a reader that rewrites the text in place (chat's chips). */
export function matches(text: string, t: Table, opts: Options = {}): (Omit<Occurrence, 'count'> & { end: number })[] {
  return scan(text, t, opts).map((o) => ({ ...o, end: o.at + o.string.length }));
}

/** One whole string read as one citation (surrounding whitespace aside), or null when it is not exactly one. */
export function parse(text: unknown, t: Table, opts: Options = {}): Occurrence | null {
  if (typeof text !== 'string') return null;
  const trimmed = text.trim();
  const all = occurrences(trimmed, t, opts);
  return all.length === 1 && all[0].string === trimmed && all[0].count === 1 ? all[0] : null;
}

// ---- one match ----

export function formOf(scope: string): Form {
  if (scope.startsWith('github/')) return 'code';
  if (scope.startsWith('house/')) return 'house';
  if (scope.startsWith('succession/')) return 'succession';
  return 'resident';
}

function read(form: Form, p: Parts, t: Table, opts: Options): Found | null {
  if (form === 'code') {
    // Code names its host and takes no server.
    if (p.server !== null || !CODE_KINDS.includes(p.kind)) return null;
    if (p.kind === 'pr' && !DIGITS.test(p.ref)) return null;
    const [pin, malformedPin] = pinOf(p.pin);
    const malformed = (p.kind === 'decision' || p.kind === 'section') && !exactRef(p.kind, p.ref) ? 'malformed ref' : malformedPin;
    return { ...base('code', p, pin, malformed, 'full'), identity: `${p.scope.slice('github/'.length)}/${p.ref}` };
  }
  // The legacy `github:pr/<n>` (sunna#139): the platform's own repository.
  if (form === 'resident' && p.scope === 'github' && p.server === null && p.kind === 'pr') {
    if (!DIGITS.test(p.ref) || p.pin !== null || p.anchor !== null) return null;
    const repo = opts.pullsRepo || null;
    return { ...base('code', p, null, null, 'legacy'), scope: repo && `github/${repo}`, identity: repo && `${repo}/${p.ref}` };
  }
  if ((form === 'house' || form === 'succession') && QUEUE_KINDS.includes(p.kind)) {
    // A queue's task, step or question (sunna#223): a record, its ref exact, a pin malformed.
    const malformed = !exactRef(p.kind, p.ref) ? 'malformed ref' : p.pin !== null ? 'malformed pin' : null;
    return { ...base(form, p, null, malformed, serverSpelling(p)), identity: p.ref };
  }
  if (form === 'house' || form === 'succession') {
    if (!HOUSE_KINDS.includes(p.kind)) return null;
    const [pin, malformedPin] = pinOf(p.pin);
    // A succession's reply has no form (apsu#71): its thread ref stays whole.
    const threadOk = p.kind !== 'thread' || (form === 'house' ? exactRef('thread', p.ref) : !p.ref.includes('/'));
    const malformed = threadOk ? malformedPin : 'malformed ref';
    const spelling: Spelling = p.kind === 'doc' ? (p.server && extname(p.ref) !== '' ? 'canonical' : 'short') : serverSpelling(p);
    return { ...base(form, p, pin, malformed, spelling), identity: p.kind === 'doc' ? withExtension(p.ref) : p.ref };
  }
  if (p.kind === 'transcript') return transcript(p);
  // Her own thread's reply (apsu#71): a record of her scope, unpinned.
  if (isThreadReply(p.kind, p.ref)) {
    const malformed = !exactRef('thread', p.ref) ? 'malformed ref' : p.pin !== null ? 'malformed pin' : null;
    return { ...base('resident', p, null, malformed, serverSpelling(p)), identity: p.ref };
  }
  if (t.records.has(p.kind)) return record(p);
  if (t.documents === 'any' || t.documents.has(p.kind)) return document(p);
  return null;
}

function record(p: Parts): Found {
  let pin: string | null = null;
  let malformed: string | null = null;
  if (NUMBERED_RECORDS.includes(p.kind) && !exactRef(p.kind, p.ref)) malformed = 'malformed ref';
  else if (p.pin !== null) [pin, malformed] = PINNABLE_RECORDS.includes(p.kind) ? pinOf(p.pin) : [null, 'malformed pin'];
  return { ...base('resident', p, pin, malformed, serverSpelling(p)), identity: p.ref };
}

function document(p: Parts): Found {
  const [pin, malformed] = pinOf(p.pin);
  const spelling: Spelling = p.server && extname(p.ref) !== '' ? 'canonical' : 'short';
  return { ...base('resident', p, pin, malformed, spelling), identity: documentPath(p.kind, p.ref) };
}

// A transcript (kumbukumbu#163): `<session>/<turn>`, canonical;
// `<session>#<turn>`, the reader's; `<session>/<sequence>`, the ledger's
// (all digits); `<session>`, the whole session. A pin is malformed.
function transcript(p: Parts): Found {
  const malformed = p.pin !== null ? 'malformed pin' : null;
  const slash = p.ref.indexOf('/');
  let identity: string;
  let spelling: Spelling;
  let anchor: string | null;
  if (slash < 0 && p.anchor === null) [identity, spelling, anchor] = [p.ref, serverSpelling(p), null];
  else if (slash < 0) [identity, spelling, anchor] = [`${p.ref}/${p.anchor}`, 'turn_anchor', null];
  else {
    const segment = p.ref.slice(slash + 1);
    [identity, spelling, anchor] = [p.ref, DIGITS.test(segment) ? 'sequence' : serverSpelling(p), p.anchor];
  }
  return { ...base('resident', p, null, malformed, spelling), identity, anchor };
}

const serverSpelling = (p: Parts): Spelling => (p.server === null ? 'short' : 'canonical');

function base(form: Form, p: Parts, pin: string | null, malformed: string | null, spelling: Spelling): Found {
  return { form, scope: p.scope, server: p.server, kind: p.kind, ref: p.ref, pin, anchor: p.anchor, identity: null, spelling, malformed };
}

// A stored citation's pin (apsu#101): what follows its last `@`
// when that is a commit, an anchor and trailing whitespace allowed after
// it; else none, and the text is its own unpinned form. Any string takes
// it, an address included. The server's Oneiroi.Ref.split_pin/1, held to
// the same table (test/fixtures/ref/pins.json).
const PIN_TAIL = /^([0-9a-f]{7,40})(?:#([A-Za-z0-9_-](?:[A-Za-z0-9_.:-]*[A-Za-z0-9_-])?))?\s*$/;

/** A stored citation without its pin, and its pin or null: `house/strut@home.example:doc/a.md@abcdef1` is `house/strut@home.example:doc/a.md` at abcdef1. */
export function splitPin(text: string): { unpinned: string; pin: string | null } {
  const at = text.lastIndexOf('@');
  const m = at < 0 ? null : PIN_TAIL.exec(text.slice(at + 1));
  if (!m) return { unpinned: text, pin: null };
  return { unpinned: `${text.slice(0, at)}${m[2] ? `#${m[2]}` : ''}`, pin: m[1] };
}

// A pin as written: none, a commit, or malformed (`@`, `@xyz`, `@12`).
function pinOf(raw: string | null): [string | null, string | null] {
  if (raw === null) return [null, null];
  const commit = raw.slice(1);
  return COMMIT.test(commit) ? [commit, null] : [null, 'malformed pin'];
}

// ---- addresses ----

// The code host's whole pull-request and blob addresses, read as their
// targets; every other address, and any inside code, is plain text.
function addresses(text: string, code: [number, number][]): Omit<Occurrence, 'count'>[] {
  const out: Omit<Occurrence, 'count'>[] = [];
  for (const m of text.matchAll(ADDRESS)) {
    if (inside(m.index ?? 0, code)) continue;
    const found = address(m[0]);
    if (found) out.push({ ...found, at: m.index ?? 0 });
  }
  return out;
}

function address(addr: string): Omit<Occurrence, 'count' | 'at'> | null {
  const pull = PULL_ADDRESS.exec(addr);
  if (pull) {
    const [whole, owner, repo, n] = pull;
    const string = whole.replace(/\/+$/, '');
    return { ...code(string, owner, repo, 'pr', n, null, null), identity: `${owner}/${repo}/${n}` };
  }
  const blob = BLOB_ADDRESS.exec(addr);
  if (blob) {
    const [string, owner, repo, commit, path, anchor] = blob;
    return { ...code(string, owner, repo, 'file', path, commit, anchor ?? null), identity: `${owner}/${repo}/${path}` };
  }
  return null;
}

function code(string: string, owner: string, repo: string, kind: string, ref: string, pin: string | null, anchor: string | null): Omit<Occurrence, 'count' | 'at'> {
  return { string, bare: string, form: 'code', scope: `github/${owner}/${repo}`, server: null, kind, ref, pin, anchor, identity: null, spelling: 'address', malformed: null };
}

// ---- exclusions ----

// The ranges no citation is read inside: fenced blocks, inline code spans
// and addresses, each `[from, to)`.
function exclusions(text: string): [number, number][] {
  const addrs: [number, number][] = [...text.matchAll(ADDRESS)].map((m) => [m.index ?? 0, (m.index ?? 0) + m[0].length]);
  return [...codeRanges(text), ...addrs];
}

/**
 * The ranges of `text` inside code, fenced blocks and inline spans, as
 * the grammar excludes them, the code host's addresses included; a
 * reader that rewrites text in place uses this to leave code as written.
 */
export function codeRanges(text: string): [number, number][] {
  const fenced = fences(text);
  const spans: [number, number][] = [];
  for (const m of text.matchAll(SPAN)) {
    const at = m.index ?? 0;
    if (!inside(at, fenced)) spans.push([at, at + m[0].length]);
  }
  return [...fenced, ...spans];
}

// A fence opens on a line of three or more backticks or tildes and closes
// on the next line of the same; an unclosed one runs to the end.
function fences(text: string): [number, number][] {
  const lines = [...text.matchAll(FENCE_LINE)].map((m) => ({ from: m.index ?? 0, to: (m.index ?? 0) + m[0].length, mark: m[1][0] }));
  const out: [number, number][] = [];
  let i = 0;
  while (i < lines.length) {
    const open = lines[i];
    const close = lines.findIndex((l, j) => j > i && l.mark === open.mark);
    if (close < 0) {
      out.push([open.from, text.length]);
      break;
    }
    out.push([open.from, lines[close].to]);
    i = close + 1;
  }
  return out;
}

const inside = (at: number, ranges: [number, number][]) => ranges.some(([from, to]) => at >= from && at < to);

// ---- forms ----

export type CanonicalError = 'malformed' | 'no_repository' | 'sequence' | 'server_name_absent';

/**
 * The string a write stores (apsu#63): the full form, with the server for
 * every scope but code's, a document with its extension, a turn as
 * `<session>/<turn>`, a pull request as `github/<owner>/<repo>:pr/<n>`.
 * `server` is this server's name, used where the occurrence names none.
 */
export function canonical(o: Occurrence, server: string | null): { ok: string } | { error: CanonicalError } {
  if (o.malformed) return { error: 'malformed' };
  // A decision's short form is stored exactly as written (seshat#169).
  if (o.spelling === 'short_decision' || o.spelling === 'short_section' || o.spelling === 'short_task') return { ok: o.string };
  if (o.form === 'code') return o.scope === null ? { error: 'no_repository' } : { ok: `${o.scope}:${o.kind}/${o.ref}${pinPart(o.pin)}${anchorPart(o.anchor)}` };
  if (o.spelling === 'sequence') return { error: 'sequence' };
  const at = o.server ?? server;
  if (at === null) return { error: 'server_name_absent' };
  return { ok: `${o.scope}@${at}:${o.kind}/${canonicalRef(o)}${pinPart(o.pin)}${anchorPart(o.anchor)}` };
}

function canonicalRef(o: Occurrence): string {
  if (o.kind === 'transcript') return o.identity ?? o.ref;
  if ((o.form === 'house' || o.form === 'succession') && o.kind === 'doc') return withExtension(o.ref);
  if (o.form === 'resident' && o.identity === documentPath(o.kind, o.ref)) return withExtension(o.ref);
  return o.ref;
}

const pinPart = (pin: string | null) => (pin ? `@${pin}` : '');
const anchorPart = (anchor: string | null) => (anchor ? `#${anchor}` : '');

/** A path's extension as Elixir's `Path.extname/1` reads it: from the last `.` of its last segment, none for a leading one. */
export function extname(path: string): string {
  const name = path.slice(path.lastIndexOf('/') + 1);
  const dot = name.lastIndexOf('.');
  return dot > 0 ? name.slice(dot) : '';
}

/** A ref with its extension: `.md` when it has none. */
export const withExtension = (ref: string) => (extname(ref) === '' ? `${ref}.md` : ref);

/**
 * The file a document citation names: `writing/the-bake-off` is
 * `writing/the-bake-off.md`, a ref with an extension is the path itself,
 * a root kind's is its name at the root, and an anchor after `#` is not
 * part of it.
 */
export function documentPath(kind: string, ref: string): string {
  const name = withExtension(ref.split('#')[0]);
  return ROOT_KINDS.includes(kind) ? name : `${kind}/${name}`;
}

/** A code citation's address on its host: a pull request's page, or a file's at its pin (its lines anchored); null for a legacy one whose repository is unnamed, or a file with no pin. */
export function codeAddress(o: Pick<Occurrence, 'form' | 'scope' | 'kind' | 'ref' | 'pin' | 'anchor'>): string | null {
  if (o.form !== 'code' || !o.scope) return null;
  const repo = o.scope.slice('github/'.length);
  if (o.kind === 'pr') return `https://github.com/${repo}/pull/${o.ref}`;
  if (o.kind === 'file' && o.pin) return `https://github.com/${repo}/blob/${o.pin}/${o.ref}${o.anchor ? `#${o.anchor}` : ''}`;
  return null;
}
