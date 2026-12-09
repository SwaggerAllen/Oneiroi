import { describe, expect, it } from 'vitest';
import { citationHref, hrefOf, pieces } from './paths';

describe('paths in an ask (brain#90)', () => {
  it('finds files and folders and leaves the rest as text', () => {
    const p = pieces('Read design/p23-r1-domains-per-message.md, then human-correspondence/ and say yes/no.');
    expect(p.filter((x) => 'path' in x).map((x) => ('path' in x ? x.path : ''))).toEqual(['design/p23-r1-domains-per-message.md', 'human-correspondence/']);
    expect(p.map((x) => ('path' in x ? x.path : x.text)).join('')).toBe('Read design/p23-r1-domains-per-message.md, then human-correspondence/ and say yes/no.');
  });

  it('a web address is a link of its own, never read as a repo path', () => {
    const p = pieces('The §0 test: https://github.com/SwaggerAllen/Oneiroi/blob/main/test/zero_test.exs. Then design/x.md');
    expect(p.filter((x) => 'path' in x)).toEqual([
      { path: 'https://github.com/SwaggerAllen/Oneiroi/blob/main/test/zero_test.exs', href: 'https://github.com/SwaggerAllen/Oneiroi/blob/main/test/zero_test.exs', external: true },
      { path: 'design/x.md', href: '#/records/doc/design/x.md' },
    ]);
    expect(p.map((x) => ('path' in x ? x.path : x.text)).join('')).toBe('The §0 test: https://github.com/SwaggerAllen/Oneiroi/blob/main/test/zero_test.exs. Then design/x.md');
  });

  it('a file opens in the viewer, a folder in the tree', () => {
    expect(hrefOf('scratch/creation-gift-guidance.md')).toBe('#/records/doc/scratch/creation-gift-guidance.md');
    expect(hrefOf('human-correspondence/')).toBe('#/records/dir/human-correspondence');
  });
});

// The screen showing a citation decides its address (client#37).
describe('citationHref', () => {
  const doc = { doc: 'lily:design/rivers.md' };
  it("links a document on a Work screen to Work's version", () => {
    expect(citationHref({ kind: 'work' }, doc)).toBe('#/work/doc/lily%3Adesign/rivers.md');
    expect(citationHref({ kind: 'work' }, { doc: 'house/rookery:doc/plans/week.md' })).toBe('#/work/doc/house/rookery%3Adoc/plans/week.md');
  });

  it("links the same document in a resident's Records to her version, and a house document in the house's to the house's", () => {
    expect(citationHref({ kind: 'resident', slug: 'lily' }, doc)).toBe('#/r/lily/records/doc/design/rivers.md');
    expect(citationHref({ kind: 'house' }, { doc: 'house/rookery:doc/plans/week.md' })).toBe('#/house/records/doc/plans/week.md');
  });

  it("links a task's or an activity's citation to its Work address on any screen", () => {
    expect(citationHref({ kind: 'resident', slug: 'lily' }, { task: 12 })).toBe('#/work/task/12');
    expect(citationHref({ kind: 'house' }, { task: 12, act: '12.3' })).toBe('#/work/task/12/act/12.3');
    expect(citationHref({ kind: 'work' }, { task: 12 })).toBe('#/work/task/12');
  });

  it("links a document cited in a letter shown in her chat by the screen showing it: her workspace's", () => {
    // The letter came from Work's task; the screen is hers, so the link is hers.
    expect(citationHref({ kind: 'resident', slug: 'lily' }, { doc: 'lily:design/rivers.md@abc1234' })).toBe('#/r/lily/records/doc/design/rivers.md');
  });

  it('names nothing for a citation that is no document', () => {
    expect(citationHref({ kind: 'work' }, { doc: 'slot:design' })).toBeNull();
  });
});
