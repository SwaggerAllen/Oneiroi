import { describe, expect, it } from 'vitest';
import { STREAMS } from '../../api/streams';
import { BELLS, BY_PREFIX, DOC_CONTEXT, fresh, houseKeys, isBell, keysFor, orderKeys, type Notice } from './notices';
import { chatKey, sessionsKey } from '../chat/keys';
import { settingsKey } from '../settings/keys';
import { residentKey, unreadKey } from '../state/keys';
import { timeKey } from '../time/keys';

const n = (stream: string, position = 1): Notice => ({ kind: 'X', stream, ref: null, position });

describe('notices', () => {
  // The prefixes are the server's stream names (apsu#46), generated into
  // api/streams.ts: a prefix the server never sends invalidates nothing.
  it('names only streams the server sends', () => {
    const server = new Set<string>(STREAMS);
    expect(Object.keys(BY_PREFIX).filter((p) => !server.has(p))).toEqual([]);
  });

  it('maps a stream to the areas that show it', () => {
    expect(keysFor('r1', n('conversation-main'))).toEqual([
      chatKey('r1'),
      sessionsKey('r1'),
      residentKey('r1', 'capture-failures'),
      unreadKey(),
    ]);
    expect(keysFor('r1', n('journal'))).toEqual([timeKey('r1')]);
  });

  it('refreshes the resident’s visible outputs when the turn’s retrieval is recorded', () => {
    expect(keysFor('r1', { ...n('conversation-main'), kind: 'RetrievalRecorded' })).toContainEqual(residentKey('r1', 'records'));
    expect(keysFor('r1', { ...n('conversation-main'), kind: 'RetrievalRecorded' })).toContainEqual(residentKey('r1', 'threads'));
    expect(keysFor('r1', { ...n('conversation-main'), kind: 'RetrievalRecorded' })).toContainEqual(residentKey('r1', 'mail', 'letters'));
  });

  it('never reads the bell again for a notice: its list is pushed (brain#94)', () => {
    expect(keysFor('r1', n('work'))).toEqual([
      sessionsKey('r1'),
      residentKey('r1', 'bell', 'hers'),
      settingsKey('r1'),
    ]);
  });

  // seshat#134 to #141: the stream is named whole, never read as `memory`'s.
  it('reads memory reports and what waits on her again for a memory-reports notice', () => {
    expect(keysFor('r1', n('memory-reports'))).toEqual([residentKey('r1', 'memory-reports'), residentKey('r1', 'bell', 'hers')]);
    expect(keysFor('r1', n('memory'))).toEqual([residentKey('r1', 'memory'), chatKey('r1'), residentKey('r1', 'bell', 'hers')]);
  });

  it('invalidates the whole resident for a stream it does not know', () => {
    expect(keysFor('r1', n('something-new'))).toEqual([residentKey('r1')]);
  });

  it('coalesces the same position announced by several projectors', () => {
    const seen = new Set<number>();
    expect(fresh(seen, n('memory', 7))).toBe(true);
    expect(fresh(seen, n('memory', 7))).toBe(false);
    expect(fresh(seen, n('memory', 8))).toBe(true);
  });

  it('reads her threads and the document screens again when a thread of hers is written', () => {
    expect(keysFor('r1', { kind: 'ThreadWritten', stream: 'threads', ref: 'threads/7', position: 3 })).toEqual([residentKey('r1', 'threads'), DOC_CONTEXT]);
  });

  it('reads the queue again for a queue notice, and the house and unread for a thread', () => {
    // The bell lists what of the queue waits on him: read again with it.
    expect(houseKeys(n('queue'))).toEqual([['household', 'queue'], BELLS]);
    expect(isBell(residentKey('r1', 'bell'))).toBe(true);
    expect(isBell(residentKey('r1', 'bell', 'hers'))).toBe(true);
    expect(isBell(['household', 'queue'])).toBe(false);
    expect(houseKeys(n('threads'))).toEqual([['household'], unreadKey()]);
  });

  // apsu#98: a queue notice whose fold named what it reaches reads only that.
  it('reads the backlog and the order’s reads alone for a backlog notice, and the whole queue when the tasks are named too', () => {
    const queue = ['household', 'queue'];
    const backlog = { ...n('queue'), kind: 'BacklogArranged', changed: ['backlog'], revision: 'r2' };
    expect(houseKeys(backlog)).toEqual(orderKeys(queue));
    expect(houseKeys(backlog)).not.toContainEqual(queue);
    expect(houseKeys(backlog)).not.toContainEqual(BELLS);
    expect(houseKeys({ ...backlog, changed: ['backlog', 'tasks'] })).toEqual([queue, BELLS]);
    // A name the table does not know reads everything: over-reading is safe, missing a change is not.
    expect(houseKeys({ ...backlog, changed: ['something-new'] })).toEqual([queue, BELLS]);
    expect(houseKeys({ ...backlog, changed: [] })).toEqual([queue, BELLS]);
  });

  // The witness, 2026-11-26: pages are pushed to, not polled.
  it('reads her succession pages again for a succession notice', () => {
    expect(keysFor('r1', n('succession'))).toEqual([residentKey('r1', 'succession')]);
  });

  it('reads the house again for its charter, and its turns and activity for a round or the sheet', () => {
    expect(houseKeys(n('household'))).toEqual([['household']]);
    for (const stream of ['rounds', 'sheet']) {
      expect(houseKeys(n(stream))).toEqual([
        ['household', 'turns'],
        ['household', 'activity'],
      ]);
    }
  });

  // A react on a house thread's post (seshat#160): its thread's reads
  // alone, never the unread counts, the queue or a bell, and never the
  // charter's generic household branch.
  it("reads the house's thread reads alone for a react on a thread's post", () => {
    const covers = (keys: unknown[][], key: unknown[]) => keys.some((k) => k.every((x, i) => x === key[i]));
    const keys = houseKeys(n('household-reacts-h1'));
    expect(keys).toEqual([['household', 'thread'], ['household', 'shelf'], ['household', 'reacts']]);
    expect(covers(keys, ['household', 'thread', 'threads/quiet-mornings'])).toBe(true);
    expect(covers(keys, ['household', 'shelf'])).toBe(true);
    expect(covers(keys, unreadKey())).toBe(false);
    expect(covers(keys, ['household', 'queue', 'task', 1])).toBe(false);
    expect(covers(keys, BELLS)).toBe(false);
    expect(covers(keys, ['household', 'contract'])).toBe(false);
    expect(houseKeys(n('household-reacts'))).toEqual(keys);
  });

  // Work's tabs (client#33 to #35, client#85): pushed, never polled.
  it("reads Work's Chat and unread again on a thread written, and its Questions, Records and task counts on a queue notice", () => {
    const covers = (keys: unknown[][], key: unknown[]) => keys.some((k) => k.every((x, i) => x === key[i]));
    const thread = houseKeys(n('threads-h1'));
    expect(covers(thread, ['household', 'work', 'threads', {}])).toBe(true);
    expect(covers(thread, unreadKey())).toBe(true);
    expect(covers(thread, ['household', 'queue', 'task', 1])).toBe(true);
    const queue = houseKeys(n('queue-h1'));
    for (const key of [['household', 'queue', 'questions'], ['household', 'queue', 'records'], ['household', 'queue', 'task', 1]]) expect(covers(queue, key)).toBe(true);
  });
});

