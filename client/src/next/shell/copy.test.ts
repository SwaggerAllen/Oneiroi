import { expect, it } from 'vitest';
import { CODE_KINDS, GRAMMAR_VERSION, HOUSE_KINDS, occurrences, parse, RECORD_KINDS, ROOT_KINDS, STORED, table } from './citation';
import { buildCitation, coverage, reviewed, rowFor, spellings } from './copy';

const server = 'home.example';
const house = 'house/strut';
const code = 'github/SwaggerAllen/Oneiroi';
const succession = 'succession/lily-7';
const path = 'shared/lily/design/ui-spike-04-promote.md';
const targets: [string, string, string | number, string?][] = [
  [house, 'doc', path, '3c1ff9fae876'],
  [house, 'doc', path, '9f31c2a'],
  ['lily', 'design', 'ui-spike-07-composer.md', '6488a9c'],
  [house, 'task', 196],
  [house, 'step', '196.3'],
  [house, 'question', '193.1/q2'],
  [house, 'thread', '2026-12-13-some-ui-changes-that-i-ve-been-mulling/4', '45f732b'],
  ['lily', 'transcript', 'main/t1'],
  ['lily', 'bookmark', 42],
  ['lily', 'letter', 3114],
  ['lily', 'noun', 'lantern'],
  ['lily', 'alias', 'lamp'],
  ['lily', 'observation', 'light'],
  ['lily', 'statement', 'plan'],
  ['lily', 'candidate', 'quote'],
  ['lily', 'doc', 'github/SwaggerAllen/Oneiroi/systems/apsu.md', 'a1b2c3d'],
  ['lily', 'web', 'db9eb4c6236ec75f', 'd2c3b4a'],
  [succession, 'thread', 'step-pool', 'f1a2b3c'],
  [code, 'pr', 310],
  [code, 'decision', 'systems/apsu/64', '39597c9'],
  [code, 'decision', 'systems/kumbukumbu/memory/3', '39597c9'],
  [code, 'section', 'design/oneiroi-spec/9', '39597c9'],
];

it('8. Round trip, on valid fixtures — strings for the server write', () => {
  const fixture = Object.values(import.meta.glob<string[]>('../../../../test/fixtures/ref/copy.json', { eager: true, import: 'default' }))[0];
  expect(targets.map(([scope, kind, target, pin]) => buildCitation({ scope, kind, target, pin }, server))).toEqual(fixture.map((ok) => ({ ok })));
});

it('15. Code — decision and section parts', () => {
  expect(targets.slice(-3).map(([scope, kind, target, pin]) => buildCitation({ scope, kind, target, pin }, null))).toEqual([
    { ok: 'github/SwaggerAllen/Oneiroi:decision/systems/apsu/64@39597c9' },
    { ok: 'github/SwaggerAllen/Oneiroi:decision/systems/kumbukumbu/memory/3@39597c9' },
    { ok: 'github/SwaggerAllen/Oneiroi:section/design/oneiroi-spec/9@39597c9' },
  ]);
});

it('17. Coverage holds, and drift fails it', () => {
  expect(reviewed, 'derive the coverage table again').toBe(GRAMMAR_VERSION);
  const scopes = { house, succession, code, resident: 'lily' };
  const kinds = { house: HOUSE_KINDS, succession: HOUSE_KINDS, code: CODE_KINDS, resident: [...RECORD_KINDS, ...ROOT_KINDS, '*', 'thread', 'folder'] };
  for (const form of Object.keys(scopes) as (keyof typeof scopes)[]) {
    expect(new Set(coverage.filter((r) => r.form === form).map((r) => r.kind)), form).toEqual(new Set(kinds[form]));
  }
  type Fixture = { texts: { text: string }[]; document_kinds?: string[] };
  const fixtures = Object.values(import.meta.glob<Fixture>('../../../../test/fixtures/ref/{grammar,corpus}.json', { eager: true, import: 'default' }));
  expect(fixtures).toHaveLength(2);
  expect(coverage.filter((r) => !r.control).map((r) => [r.form, r.kind, r.nested])).toEqual([
    ['resident', 'thread', false],
    ['succession', 'thread', true],
  ]);
  const grammar = table(
    RECORD_KINDS,
    fixtures.flatMap((f) => f.document_kinds ?? []),
  );
  const seen = new Set<string>();
  for (const { text } of fixtures.flatMap((f) => f.texts)) {
    for (const o of occurrences(text, grammar)) {
      seen.add(o.spelling);
      const policy = o.malformed ? 'disabled' : spellings[o.spelling];
      expect(policy, o.string).toBeDefined();
      expect(rowFor(o.form, o.kind, o.ref), o.string).toBeDefined();
    }
  }
  expect(seen).toEqual(new Set(Object.keys(spellings)));
  for (const row of coverage) {
    if (!row.control) {
      expect(row).toMatchObject({ kind: 'thread', pin: 'none' });
      expect(buildCitation({ scope: scopes[row.form], kind: row.kind, target: row.sample }, server)).toHaveProperty('error');
      continue;
    }
    const kind = row.kind === '*' ? 'design' : row.kind;
    const scope = scopes[row.form];
    const pin = row.pin === 'none' ? null : 'abcdef1';
    const result = buildCitation({ scope, kind, target: row.sample, pin }, server);
    if ('error' in result) throw new Error(JSON.stringify({ row, result }));
    expect(parse(result.ok, STORED), result.ok).toMatchObject({
      form: row.form,
      scope,
      kind,
      ref: row.sample,
      pin,
      server: row.needsName ? server : null,
      spelling: row.needsName ? 'canonical' : 'full',
      malformed: null,
    });
  }
});
