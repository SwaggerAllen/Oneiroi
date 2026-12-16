import { describe, expect, it } from 'vitest';
import { citationHref, citationLink, hrefOf, pieces } from './paths';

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
    expect(citationHref({ kind: 'resident', slug: 'lily' }, { doc: 'lily:bookmark/3' })).toBeNull();
    expect(citationHref({ kind: 'resident', slug: 'lily' }, { doc: '`lily:design/x.md`' })).toBeNull();
  });

  // client#38: read through the grammar, never across servers (apsu#64).
  it("follows a server-qualified citation only when the server is this one's", () => {
    const there = { doc: 'lily@home.example:design/rivers.md' };
    expect(citationHref({ kind: 'resident', slug: 'lily' }, there)).toBeNull();
    expect(citationHref({ kind: 'resident', slug: 'lily' }, there, 'home.example')).toBe('#/r/lily/records/doc/design/rivers.md');
    expect(citationHref({ kind: 'work' }, there)).toBe('#/work/doc/lily%40home.example%3Adesign/rivers.md');
  });
});

describe('citationLink (client#38 and #39)', () => {
  const lily = { kind: 'resident', slug: 'lily' } as const;
  it("links code to its host's address, and the rest through citationHref", () => {
    expect(citationLink(lily, 'github/o/r:pr/12')).toEqual({ href: 'https://github.com/o/r/pull/12', external: true });
    expect(citationLink(lily, 'https://github.com/o/r/blob/abcdef0/lib/a.ex#L3')).toEqual({ href: 'https://github.com/o/r/blob/abcdef0/lib/a.ex#L3', external: true });
    expect(citationLink(lily, 'github:pr/12')).toBeNull();
    expect(citationLink(lily, 'house/rookery:thread/t-9')).toEqual({ href: '#/house/records/doc/threads/t-9', external: false });
    expect(citationLink(lily, 'scarlett:writing/b')).toEqual({ href: '#/r/scarlett/records/doc/writing/b.md', external: false });
    expect(citationLink(lily, 'succession/lily-1:thread/t-9')).toBeNull();
    expect(citationLink({ kind: 'work' }, 'github/o/r:pr/12')).toEqual({ href: 'https://github.com/o/r/pull/12', external: true });
  });

  it.each([lily, { kind: 'house' } as const, { kind: 'work' } as const])('links each house queue target to Work from $kind', (screen) => {
    expect(citationLink(screen, 'house/strut:task/55')).toEqual({ href: '#/work/task/55', external: false });
    expect(citationLink(screen, 'house/strut:step/55.12')).toEqual({ href: '#/work/task/55/act/55.12', external: false });
    expect(citationLink(screen, 'house/strut:question/54.8/q1')).toEqual({ href: '#/work/task/54/act/54.8', external: false });
    expect(citationLink(screen, 'house/strut:step/66')).toBeNull();
    expect(citationLink(screen, 'succession/lily-7:step/3.2')).toBeNull();
  });

  it('uses unpinned document addresses and keeps server and record boundaries on every screen', () => {
    const work = { kind: 'work' } as const;
    const qualified = 'house/strut@home.example:task/55';
    expect(citationLink(work, qualified)).toBeNull();
    expect(citationLink(work, qualified, 'home.example')).toEqual({ href: '#/work/task/55', external: false });
    expect(citationLink(work, 'house/strut:doc/plans/week.md@abc1234')).toEqual({ href: '#/work/doc/house/strut%3Adoc/plans/week.md', external: false });
    expect(citationLink(lily, 'scarlett:thread/t-1/2')).toBeNull();
    expect(citationLink(work, 'lily:letter/12')).toBeNull();
  });
});
