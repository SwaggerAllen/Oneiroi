import { describe, expect, it } from 'vitest';
import { REVISION_TARGETS } from '../soul/soul';
import { RECORD_KINDS, documentPath, linkCitations, parseCite, targetsFor } from './cite';

interface Grammar {
  slug: string;
  record_kinds: string[];
  taggable_kinds: string[];
  texts: { text: string; citations: { kind: string; ref: string }[] }[];
  document_paths: { kind: string; ref: string; path: string }[];
}

// The grammar the server holds Oneiroi.Ref to (test/oneiroi/kernel/ref_test.exs).
const GRAMMAR = Object.values(
  import.meta.glob<Grammar>('../../../../test/fixtures/ref/grammar.json', { eager: true, import: 'default' }),
)[0];

interface Corpus {
  slug: string;
  texts: { text: string; citations: { kind: string; ref: string }[]; client?: { kind: string; ref: string }[] }[];
}

// Shapes from a resident's own documents, de-identified; `client` where this side differs today.
const CORPUS = Object.values(
  import.meta.glob<Corpus>('../../../../test/fixtures/ref/corpus.json', { eager: true, import: 'default' }),
)[0];

describe('citations', () => {
  it('links her own citations and parses them back', () => {
    const out = linkCitations('Written in a round — lily:etymologies/oneiric, and lily:bookmark/360.', 'lily');
    expect(out).toBe(
      'Written in a round — [etymologies/oneiric](cite:lily:etymologies/oneiric), and [bookmark/360](cite:lily:bookmark/360).',
    );
    expect(parseCite('cite:lily:bookmark/360')).toEqual({ slug: 'lily', kind: 'bookmark', ref: '360' });
  });

  it('leaves code, URLs and other words alone', () => {
    expect(linkCitations('run `lily:bookmark/1` as is', 'lily')).toBe('run `lily:bookmark/1` as is');
    expect(linkCitations('see https://example.com/doc/1', 'lily')).toBe('see https://example.com/doc/1');
    expect(linkCitations('note:see/this', 'lily')).toBe('note:see/this');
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

  it('reads the grammar the server reads', () => {
    expect([...RECORD_KINDS]).toEqual(GRAMMAR.record_kinds);
    expect([...REVISION_TARGETS]).toEqual(GRAMMAR.taggable_kinds);
    for (const { text, citations } of GRAMMAR.texts) {
      const hrefs = [...linkCitations(text, GRAMMAR.slug).matchAll(/\]\((cite:[^)]+)\)/g)].map((m) => parseCite(m[1]));
      expect(hrefs).toEqual(citations.map((c) => ({ slug: GRAMMAR.slug, ...c })));
    }
    for (const { kind, ref, path } of GRAMMAR.document_paths) expect(documentPath({ kind, ref })).toBe(path);
  });

  it('reads the corpus as the fixture says this side does', () => {
    for (const { text, citations, client } of CORPUS.texts) {
      const hrefs = [...linkCitations(text, CORPUS.slug).matchAll(/\]\((cite:[^)]+)\)/g)].map((m) => parseCite(m[1]));
      expect(hrefs, text).toEqual((client ?? citations).map((c) => ({ slug: CORPUS.slug, ...c })));
    }
  });
});
