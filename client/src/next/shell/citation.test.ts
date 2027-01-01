import { describe, expect, it } from 'vitest';
import { SPELLINGS, RULE_KINDS, type Occurrence, type Table, CODE_KINDS, DECISION_DOCUMENTS, GRAMMAR_VERSION, HOUSE_KINDS, QUEUE_KINDS, RECORD_KINDS, ROOT_KINDS, ambiguousNumber, canonical, codeAddress, documentPath, exactRef, isServer, occurrences, parse, STORED, table } from './citation';

type Expected = Omit<Occurrence, 'malformed'> & { canonical: string | null; malformed?: string };

interface Grammar {
  grammar_version: number;
  slug: string;
  server: string;
  pulls_repo: string;
  record_kinds: string[];
  document_kinds: string[];
  house_kinds: string[];
  code_kinds: string[];
  queue_kinds: string[];
  decision_documents: string[];
  refs: { kind: string; ref: string; exact: boolean }[];
  root_kinds: string[];
  texts: { text: string; citations: Expected[]; why?: string }[];
  document_paths: { kind: string; ref: string; path: string }[];
}

interface Corpus {
  slug: string;
  texts: { text: string; citations: { kind: string; ref: string; pin?: string }[]; occurrences: Expected[]; client?: unknown }[];
}

// The table the server holds Oneiroi.Ref.Grammar to (test/oneiroi/kernel/ref_test.exs), apsu#65.
const GRAMMAR = Object.values(import.meta.glob<Grammar>('../../../../test/fixtures/ref/grammar.json', { eager: true, import: 'default' }))[0];
const CORPUS = Object.values(import.meta.glob<Corpus>('../../../../test/fixtures/ref/corpus.json', { eager: true, import: 'default' }))[0];

const kinds = table(GRAMMAR.record_kinds, GRAMMAR.document_kinds);
const opts = { pullsRepo: GRAMMAR.pulls_repo };

describe('the citation grammar (apsu#63, client#38)', () => {
  it('opens nouns, aliases and observations as records', () => {
    const found = occurrences('lily:noun/abc lily:alias/def lily:observation/ghi', kinds);
    expect(found.map(o => o.identity)).toEqual(['abc', 'def', 'ghi']);
  });

  it('knows the kinds the table names', () => {
    expect(GRAMMAR_VERSION).toBe(GRAMMAR.grammar_version);
    expect([...RECORD_KINDS]).toEqual(GRAMMAR.record_kinds);
    expect([...HOUSE_KINDS]).toEqual(GRAMMAR.house_kinds);
    expect([...CODE_KINDS]).toEqual(GRAMMAR.code_kinds);
    expect([...ROOT_KINDS]).toEqual(GRAMMAR.root_kinds);
    expect([...QUEUE_KINDS]).toEqual(GRAMMAR.queue_kinds);
    expect([...DECISION_DOCUMENTS]).toEqual(GRAMMAR.decision_documents);
  });

  it('holds every exact ref the table names (apsu#70)', () => {
    for (const { kind, ref, exact } of GRAMMAR.refs) expect([kind, ref, exactRef(kind, ref)]).toEqual([kind, ref, exact]);
  });

  it('20. A folder, read alike', () => {
    expect(GRAMMAR_VERSION).toBe(6);
    expect(GRAMMAR.grammar_version).toBe(6);
    const text = 'lily:folder/work/influencer/task-12/@a1b2c3d';
    const folder = parse(text, kinds)!;
    expect(parse('lily@home.example:folder/work/x/', kinds)?.spelling).toBe('canonical');
    expect(folder).toMatchObject({ spelling: 'short', kind: 'folder', ref: 'work/influencer/task-12/', pin: 'a1b2c3d', identity: 'folder/work/influencer/task-12/', bare: 'lily:folder/work/influencer/task-12/' });
    expect(canonical(folder, GRAMMAR.server)).toEqual({ ok: 'lily@home.example:folder/work/influencer/task-12/@a1b2c3d' });
    expect(parse('lily:folder/x/@xyz', kinds)?.malformed).toBe('malformed pin');
    expect(parse('lily@home.example:folder/x/@xyz', kinds)).toMatchObject({ spelling: 'canonical', malformed: 'malformed pin' });
    expect(parse('lily@home.example:folder/x', kinds)).toMatchObject({ spelling: 'short', identity: 'folder/x.md' });
    expect(occurrences('`' + text + '`', kinds)).toEqual([]);
  });

  it('21. Disagreement fails', () => {
    expect(GRAMMAR_VERSION, 'grammar_version').toBe(GRAMMAR.grammar_version);

    function agree(text: string, grammar: Table, expected: Expected[]) {
      const got = occurrences(text, grammar, opts).map(({ malformed, ...o }) => {
        const c = canonical({ ...o, malformed }, GRAMMAR.server);
        return { ...o, at: [...text.slice(0, o.at)].length, canonical: 'ok' in c ? c.ok : null, ...(malformed ? { malformed } : {}) };
      });
      expect(got, text).toEqual(expected);
    }

    for (const { text, citations, why } of GRAMMAR.texts) {
      agree(text, kinds, citations);
      if (why) expect(citations, `${text} (${why})`).toEqual([]);
    }
    const corpus = table(RECORD_KINDS, ['writing', 'keepsake']);
    for (const entry of CORPUS.texts) agree(entry.text, corpus, entry.occurrences);

    const examples = GRAMMAR.texts.flatMap((t) => t.citations);
    const seen = new Set(examples.map((o) => o.kind));
    for (const kind of [...RULE_KINDS, ...RECORD_KINDS, ...ROOT_KINDS, ...HOUSE_KINDS, ...CODE_KINDS]) {
      expect(seen, `No shared text for kind ${kind}`).toContain(kind);
    }
    expect(new Set(examples.map((o) => o.spelling))).toEqual(new Set(SPELLINGS));
  });

  it('reads her own citations in the corpus as every parser must', () => {
    const corpus = table(RECORD_KINDS, ['writing', 'keepsake']);
    for (const { text, citations } of CORPUS.texts) {
      const own = occurrences(text, corpus)
        .filter((o) => o.form === 'resident' && o.scope === CORPUS.slug)
        .map((o) => ({ kind: o.kind, ref: o.ref, ...(o.pin ? { pin: o.pin } : {}) }));
      expect(own, text).toEqual(citations);
    }
    expect(CORPUS.texts.filter((t) => t.client !== undefined)).toEqual([]);
  });

  it('maps a document citation to its file', () => {
    for (const { kind, ref, path } of GRAMMAR.document_paths) expect(documentPath(kind, ref)).toBe(path);
  });

  it('reads one whole string as one citation, or none', () => {
    expect(parse('  lily:design/x.md@abc1234 ', STORED)?.pin).toBe('abc1234');
    expect(parse('lily:design/x and more', STORED)).toBeNull();
    expect(parse('lily:design/x lily:design/x', STORED)).toBeNull();
    expect(parse('slot:pr', STORED)).toBeNull();
    expect(parse('lily:recipes/bread', kinds)).toBeNull();
    expect(parse('lily:recipes/bread', STORED)?.identity).toBe('recipes/bread.md');
    expect(parse('github:pr/12', STORED)).toMatchObject({ form: 'code', scope: null, identity: null, spelling: 'legacy' });
    expect(canonical(parse('github:pr/12', STORED)!, null)).toEqual({ error: 'no_repository' });
    expect(canonical(parse('lily:bookmark/1', STORED)!, null)).toEqual({ error: 'server_name_absent' });
  });

  it('keeps the string as written without its pin', () => {
    expect(parse('house/strut@home.example:doc/a.md@abcdef1#Goals', STORED)?.bare).toBe('house/strut@home.example:doc/a.md#Goals');
    expect(parse('lily:transcript/Qk3#t-1', STORED)?.bare).toBe('lily:transcript/Qk3#t-1');
  });

  it("names a server's spelling", () => {
    expect(isServer('home.example')).toBe(true);
    expect(isServer('home')).toBe(false);
    expect(isServer('Home.example')).toBe(false);
  });

  it("reads a subsystem's decision and a house task's short form (apsu#91, apsu#92)", () => {
    // Spelled in two parts: the docs check resolves every decision citation in the tree, and sunna has no queue file yet.
    const sub = ['sunna', 'queue'].join('/');
    expect(parse(`${sub}#3`, kinds, opts)).toMatchObject({ form: 'code', kind: 'decision', ref: 'systems/sunna/queue/3', spelling: 'short_decision' });
    expect(parse(`screen:${sub}#3`, kinds, opts)).toBeNull();
    expect(parse('T9', kinds)).toMatchObject({ form: 'house', kind: 'task', ref: '9', scope: null, spelling: 'short_task' });
    expect(parse('T9', kinds, { house: 'strut' })?.scope).toBe('house/strut');
    expect(canonical(parse('T9', kinds)!, null)).toEqual({ ok: 'T9' });
    for (const prose of ['T09', 'AT9', 'T9x', 'T9/2', '#9']) expect(parse(prose, kinds), prose).toBeNull();
  });

  it('refuses a bare number as ambiguous, naming the forms to write (apsu#92)', () => {
    const words = ambiguousNumber(' #9 ');
    expect(words).toContain('#9 is ambiguous');
    for (const form of ['T9', 'PR #9', 'letter #9', 'sunna#9']) expect(words).toContain(form);
    for (const other of ['T9', 'sunna#9', '#9a', '9', 'PR #9']) expect(ambiguousNumber(other), other).toBeNull();
  });

  it("gives a code citation its host's address", () => {
    expect(codeAddress(parse('github/o/r:pr/12', STORED)!)).toBe('https://github.com/o/r/pull/12');
    expect(codeAddress(parse('github/o/r:file/lib/a.ex@abcdef0#L3-L9', STORED)!)).toBe('https://github.com/o/r/blob/abcdef0/lib/a.ex#L3-L9');
    expect(codeAddress(parse('github:pr/12', STORED)!)).toBeNull();
    expect(codeAddress(parse('github:pr/12', STORED, { pullsRepo: 'o/r' })!)).toBe('https://github.com/o/r/pull/12');
  });
});
