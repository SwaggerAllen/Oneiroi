import { afterEach, describe, expect, it } from 'vitest';
import { forget, forgetAccount, forgetOtherServers, loadRecent, remember, RECENT_MAX, TITLE_MAX } from './recent';

const SRV = 'oneiroi.example';

describe('Recent, kept on this device (client#49)', () => {
  afterEach(() => localStorage.clear());

  it('keeps each citation without its pin, the title cut to 120, newest first, once', () => {
    remember('a1', SRV, { citation: `lily@${SRV}:design/x.md@abcdef1234567`, title: 'x'.repeat(200), scope: 'resident:lily' });
    remember('a1', SRV, { citation: `lily@${SRV}:letter/3`, title: 'A letter', scope: 'resident:lily' });
    remember('a1', SRV, { citation: `lily@${SRV}:design/x.md@0000000aaaa`, title: 'Again', scope: 'resident:lily' });
    const kept = loadRecent('a1', SRV);
    expect(kept.map((e) => e.citation)).toEqual([`lily@${SRV}:design/x.md`, `lily@${SRV}:letter/3`]);
    expect(kept[0].title).toBe('Again');
    remember('a1', SRV, { citation: `lily@${SRV}:design/y.md@abcdef1`, title: 'y'.repeat(200), scope: 'resident:lily' });
    expect(loadRecent('a1', SRV)[0].title.length).toBe(TITLE_MAX);
    expect(JSON.stringify(loadRecent('a1', SRV))).not.toContain('abcdef1');
  });

  it('keeps the last 20', () => {
    for (let i = 1; i <= RECENT_MAX + 5; i += 1) remember('a1', SRV, { citation: `lily@${SRV}:letter/${i}`, title: `#${i}`, scope: 'resident:lily' });
    const kept = loadRecent('a1', SRV);
    expect(kept).toHaveLength(RECENT_MAX);
    expect(kept[0].citation).toBe(`lily@${SRV}:letter/25`);
  });

  it('deletes what it is told, a signed-out account, and entries kept under another name for this server', () => {
    remember('a1', SRV, { citation: `lily@${SRV}:letter/1`, title: '1', scope: 'resident:lily' });
    remember('a1', SRV, { citation: `lily@${SRV}:letter/2`, title: '2', scope: 'resident:lily' });
    remember('a1', 'old.example', { citation: 'lily@old.example:letter/1', title: '1', scope: 'resident:lily' });
    remember('a2', SRV, { citation: `lily@${SRV}:letter/9`, title: '9', scope: 'resident:lily' });
    forget('a1', SRV, [`lily@${SRV}:letter/1`]);
    expect(loadRecent('a1', SRV).map((e) => e.title)).toEqual(['2']);
    forgetOtherServers('a1', SRV);
    expect(loadRecent('a1', 'old.example')).toEqual([]);
    forgetAccount('a1');
    expect(loadRecent('a1', SRV)).toEqual([]);
    expect(loadRecent('a2', SRV)).toHaveLength(1);
  });

  it('drops what does not read as an entry', () => {
    localStorage.setItem(`oneiroi.citations.recent|a1|${SRV}`, JSON.stringify([{ citation: 1 }, { citation: 'x', title: 't', scope: 's', at: 'now' }]));
    expect(loadRecent('a1', SRV)).toHaveLength(1);
  });
});
