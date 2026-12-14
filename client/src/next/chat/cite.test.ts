import { describe, expect, it } from 'vitest';
import { REVISION_TARGETS } from '../soul/soul';
import { occurrences, RECORD_KINDS as KINDS, table } from '../shell/citation';
import { RECORD_KINDS, documentPath, isOwn, linkCitations, parseCite, readCite, targetsFor } from './cite';

interface Grammar {
  slug: string;
  pulls_repo: string;
  record_kinds: string[];
  document_kinds: string[];
  taggable_kinds: string[];
  texts: { text: string; citations: { string: string; kind: string; ref: string; scope: string | null; server: string | null }[] }[];
  document_paths: { kind: string; ref: string; path: string }[];
}

// The grammar the server holds Oneiroi.Ref to (test/oneiroi/kernel/ref_test.exs);
// the whole table is run against the grammar itself in shell/citation.test.ts.
const GRAMMAR = Object.values(
  import.meta.glob<Grammar>('../../../../test/fixtures/ref/grammar.json', { eager: true, import: 'default' }),
)[0];

interface Corpus {
  slug: string;
  texts: { text: string; citations: { kind: string; ref: string; pin?: string }[] }[];
}

// Shapes from a resident's own documents, de-identified (apsu#65: no `client` difference is left).
const CORPUS = Object.values(
  import.meta.glob<Corpus>('../../../../test/fixtures/ref/corpus.json', { eager: true, import: 'default' }),
)[0];

const hers = table(KINDS, ['etymologies', 'writing', 'keepsake']);
const hrefs = (out: string) => [...out.matchAll(/\]\((cite:[^)]+)\)/g)].map((m) => m[1]);

describe('citations', () => {
  it('links her own citations and parses them back', () => {
    const out = linkCitations('Written in a round — lily:etymologies/oneiric, and lily:bookmark/360.', 'lily', hers);
    expect(out).toBe(
      'Written in a round — [etymologies/oneiric](cite:lily:etymologies/oneiric), and [bookmark/360](cite:lily:bookmark/360).',
    );
    expect(parseCite('cite:lily:bookmark/360')).toEqual({ slug: 'lily', kind: 'bookmark', ref: '360' });
  });

  it('leaves code, URLs and other words alone', () => {
    expect(linkCitations('run `lily:bookmark/1` as is', 'lily', hers)).toBe('run `lily:bookmark/1` as is');
    expect(linkCitations('see https://example.com/doc/1', 'lily', hers)).toBe('see https://example.com/doc/1');
    expect(linkCitations('note:see/this', 'lily', hers)).toBe('note:see/this');
  });

  // client#38: a kind the grammar doesn't know is plain text, fences are skipped, pins and anchors kept.
  it('links no kind the grammar does not know, skips fences, and keeps pins and anchors', () => {
    expect(linkCitations('lily:recipes/bread', 'lily', hers)).toBe('lily:recipes/bread');
    expect(linkCitations('```\nlily:bookmark/2\n```', 'lily', hers)).toBe('```\nlily:bookmark/2\n```');
    expect(linkCitations('lily:writing/x.md@abc1234#Intro', 'lily', hers)).toBe('[writing/x.md@abc1234#Intro](cite:lily:writing/x.md@abc1234#Intro)');
    expect(parseCite('cite:lily:writing/x.md@abc1234#Intro')).toEqual({ slug: 'lily', kind: 'writing', ref: 'x.md', pin: 'abc1234', anchor: 'Intro' });
    expect(parseCite('cite:lily:transcript/Qk3#t-12')).toEqual({ slug: 'lily', kind: 'transcript', ref: 'Qk3/t-12' });
  });

  it("makes chips of every other scope's citations beside hers, as written", () => {
    const text = 'See house/strut:doc/plans/a.md, scarlett:writing/b, lily@home.example:bookmark/2 and github/o/r:pr/12.';
    expect(linkCitations(text, 'lily', hers)).toBe(
      'See [house/strut:doc/plans/a.md](cite:house/strut:doc/plans/a.md), [scarlett:writing/b](cite:scarlett:writing/b), [lily@home.example:bookmark/2](cite:lily@home.example:bookmark/2) and [github/o/r:pr/12](cite:github/o/r:pr/12).',
    );
    expect(parseCite('cite:house/strut:doc/plans/a.md')).toBeNull();
    expect(readCite('cite:github/o/r:pr/12')).toMatchObject({ form: 'code', kind: 'pr', ref: '12' });
  });

  it("leaves a link's own address the link it is", () => {
    expect(linkCitations('[the PR](https://github.com/o/r/pull/12)', 'lily', hers)).toBe('[the PR](https://github.com/o/r/pull/12)');
    expect(linkCitations('<https://github.com/o/r/pull/12>', 'lily', hers)).toBe('<https://github.com/o/r/pull/12>');
    expect(linkCitations('run `https://github.com/o/r/pull/12` as is', 'lily', hers)).toBe('run `https://github.com/o/r/pull/12` as is');
    expect(linkCitations('at https://github.com/o/r/pull/12.', 'lily', hers)).toBe('at [https://github.com/o/r/pull/12](cite:https://github.com/o/r/pull/12).');
  });

  it('maps a shelf citation to its document, and a record kind to none', () => {
    expect(documentPath({ kind: 'etymologies', ref: 'oneiric' })).toBe('etymologies/oneiric.md');
    expect(documentPath({ kind: 'writing', ref: 'notes.txt' })).toBe('writing/notes.txt');
    expect(documentPath({ kind: 'keepsake', ref: 'pocket-andrew' })).toBe('pocket-andrew.md');
    expect(documentPath({ kind: 'bookmark', ref: '360' })).toBeNull();
  });

  it('names a document the ways it can be cited', () => {
    expect(targetsFor('lily', 'etymologies/oneiric.md')).toEqual(['lily:etymologies/oneiric.md', 'lily:etymologies/oneiric']);
  });

  it('chips every occurrence of the shared table, and nothing else', () => {
    expect([...RECORD_KINDS]).toEqual(GRAMMAR.record_kinds);
    expect([...REVISION_TARGETS]).toEqual(GRAMMAR.taggable_kinds);
    const kinds = table(GRAMMAR.record_kinds, GRAMMAR.document_kinds);
    for (const { text, citations } of GRAMMAR.texts) {
      const chips = [...new Set(hrefs(linkCitations(text, GRAMMAR.slug, kinds)))];
      expect(chips, text).toEqual(citations.map((c) => `cite:${c.string}`));
      // Hers open her peek; every other is a chip beside hers.
      const own = chips.map(readCite).filter((o) => o !== null && isOwn(o, GRAMMAR.slug));
      expect(own.map((o) => o?.string), text).toEqual(
        occurrences(text, kinds)
          .filter((o) => o.form === 'resident' && o.scope === GRAMMAR.slug && o.server === null)
          .map((o) => o.string),
      );
    }
    for (const { kind, ref, path } of GRAMMAR.document_paths) expect(documentPath({ kind, ref })).toBe(path);
  });

  it('reads the corpus as every parser must', () => {
    const kinds = table(GRAMMAR.record_kinds, ['writing', 'keepsake']);
    for (const { text, citations } of CORPUS.texts) {
      const own = hrefs(linkCitations(text, CORPUS.slug, kinds))
        .map((h) => readCite(h))
        .filter((o) => o?.form === 'resident' && o.scope === CORPUS.slug)
        .map((o) => ({ kind: o!.kind, ref: o!.ref, ...(o!.pin ? { pin: o!.pin } : {}) }));
      expect(own, text).toEqual(citations);
    }
  });
});
