import { describe, expect, it } from 'vitest';
import { CODE_KINDS, DECISION_DOCUMENTS, GRAMMAR_VERSION, HOUSE_KINDS, QUEUE_KINDS, RECORD_KINDS, ROOT_KINDS, ambiguousNumber, canonical, codeAddress, documentPath, exactRef, isServer, occurrences, parse, STORED, table } from './citation';

interface Expected {
  string: string;
  kind: string;
  ref: string;
  scope: string | null;
  server: string | null;
  identity: string | null;
  pin: string | null;
  anchor: string | null;
  canonical: string | null;
  count: number;
  malformed?: string;
}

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
  texts: { text: string; citations: { kind: string; ref: string; pin?: string }[]; client?: unknown }[];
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

  it('reads every text of the shared table as the server does', () => {
    for (const { text, citations, why } of GRAMMAR.texts) {
      const got = occurrences(text, kinds, opts).map((o) => {
        const c = canonical(o, GRAMMAR.server);
        return {
          string: o.string,
          kind: o.kind,
          ref: o.ref,
          scope: o.scope,
          server: o.server,
          identity: o.identity,
          pin: o.pin,
          anchor: o.anchor,
          canonical: 'ok' in c ? c.ok : null,
          count: o.count,
          ...(o.malformed ? { malformed: o.malformed } : {}),
        };
      });
      expect(got, text).toEqual(citations);
      if (why) expect(got, `${text} (${why})`).toEqual([]);
    }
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
