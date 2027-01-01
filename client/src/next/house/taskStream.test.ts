import { describe, expect, it } from 'vitest';
import type { HouseDoc, HousePost } from '../../api/client';
import type { QueueTaskPage } from '../../api/types';
import { arrivals, isNew, readMark, streamWindow, taskStream, type Entry } from './taskStream';

const me = 'witness:a1';
const at = (minute: number) => `2026-12-30T20:${String(minute).padStart(2, '0')}:00Z`;
const doc = (...replies: HousePost[]): HouseDoc => ({ title: 'Task', content: '', path: 'threads/work-task-199', replies });
const post = (reply: number, time: string, by_kind = 'resident', line = ''): HousePost => ({
  path: `replies/${reply}`,
  meta: { reply: String(reply), at: time, by_kind, by_id: by_kind === 'witness' ? 'a1' : 'r1', line },
  body: 'Same note',
});
const row = (event_number: number | null, time = at(5), ordinal = 0): QueueTaskPage['history'][number] => ({
  event_number, ordinal: event_number === null ? null : ordinal, id: (event_number ?? 0) + ordinal, at: time, what: 'decided', act_id: '199.3',
  actor_kind: 'resident', actor_id: 'r1', note: 'Same note', outcome: 'changes', pin: null,
});
const ids = (entries: Entry[]) => entries.map((entry) => entry.id);

describe("The task's thread with its history (client#80 to #82)", () => {
  it('2 leaves both reads intact through paging, order and filter changes', () => {
    const thread = doc(post(2, at(2)), post(1, at(1)));
    const history = Array.from({ length: 40 }, (_, i) => row(40 - i));
    const before = structuredClone({ thread, history });
    const all = taskStream(thread, history, 'all');
    const page = streamWindow(all, null, true);
    streamWindow(all, page.next, false);
    taskStream(thread, history, 'events');
    expect({ thread, history }).toEqual(before);
  });

  it('3 a review line stays until its numbered row arrives', () => {
    const thread = doc(post(1, at(10), 'platform', 'review:9001'));
    const before = taskStream(thread, [], 'all');
    const after = taskStream(thread, [row(9001)], 'all');
    expect(ids(before)).toEqual(['t:1']);
    expect(ids(after)).toEqual(['h:9001:0']);
    expect(arrivals(before, after).replaced).toEqual(after);
  });

  it('4 identical notes and times never match different numbers', () => {
    const thread = doc(...[9001, 9002, 9003].map((n) => post(n, at(5), 'platform', `review:${n}`)));
    expect(ids(taskStream(thread, [row(9002), row(9001)], 'all'))).toEqual(['h:9001:0', 'h:9002:0', 't:9003']);
  });

  it('a key on a person’s post never hides it', () => {
    const thread = doc(post(1, at(5), 'resident', 'review:9001'));
    expect(ids(taskStream(thread, [row(9001)], 'all'))).toEqual(['h:9001:0', 't:1']);
  });

  it('5 both repointed steps survive in ordinal order, newest first the reverse', () => {
    const thread = doc(post(1, at(5), 'platform', 'event:9100'));
    const rows = [{ ...row(9100, at(5), 1), act_id: '199.4' }, row(9100)];
    const all = taskStream(thread, rows, 'all');
    expect(ids(streamWindow(all, null, false).drawn)).toEqual(['h:9100:0', 'h:9100:1']);
    expect(ids(streamWindow(all, null, true).drawn)).toEqual(['h:9100:1', 'h:9100:0']);
  });

  it('5 shows the board move in ordinal order oldest first and in reverse newest first', () => {
    const rows = [{ ...row(9300, at(5), 1), what: 'joined batch 4' }, { ...row(9300), what: 'left batch 3' }];
    const all = taskStream(doc(), rows, 'all');
    const moves = (newest: boolean) => streamWindow(all, null, newest).drawn.map((entry) => entry.kind === 'history' && entry.row.what);
    expect(moves(false)).toEqual(['left batch 3', 'joined batch 4']);
    expect(moves(true)).toEqual(['joined batch 4', 'left batch 3']);
  });

  it('6 unproved lines stay with events, links and the trunk with posts', () => {
    const replies = ['draft:a@commit', '', 'event:99', 'event:99a', 'other:99'].map((key, i) => post(i + 1, at(5), 'platform', key));
    const thread = doc(...replies, post(6, at(5), 'link', 'link:work#1'));
    thread.trunk = { path: 'trunk', meta: { posted_at: at(1), by_kind: 'platform' }, body: 'Task #199' };
    const history = [{ ...row(null), id: 99 }];
    const events = ['h:id:99', 't:1', 't:2', 't:3', 't:4', 't:5'];
    expect(ids(taskStream(thread, history, 'all'))).toEqual(['t:trunk', ...events, 't:6']);
    expect(ids(taskStream(thread, history, 'events'))).toEqual(events);
    expect(ids(taskStream(thread, history, 'posts'))).toEqual(['t:trunk', 't:6']);
    expect(ids(taskStream(thread, [row(99)], 'events'))).toEqual(['h:99:0', 't:1', 't:2', 't:4', 't:5']);
  });

  it('12 distinguishes late arrivals from new entries at the newest end', () => {
    const thread = doc(post(1, at(5)), post(2, at(12)));
    const before = taskStream(thread, [], 'all');
    const after = taskStream(thread, [row(9, at(9)), row(13, at(13))], 'all');
    expect(ids(after)).toEqual(['t:1', 'h:9:0', 't:2', 'h:13:0']);
    expect(arrivals(before, after)).toEqual({ fresh: [after[3]], earlier: [after[1]], replaced: [] });
  });

  it('13 ties use row number, ordinal and reply, with microseconds before all three', () => {
    const tie = '2026-12-30T20:10:05.120000Z';
    const later = '2026-12-30T20:10:05.120400Z';
    const thread = doc(post(1, later), post(3, tie), post(2, '2026-12-30T12:10:05.12-08:00'));
    const entries = taskStream(thread, [row(10, tie), row(2, tie), row(1, later)], 'all');
    const expected = ['h:2:0', 'h:10:0', 't:2', 't:3', 'h:1:0', 't:1'];
    expect(ids(entries)).toEqual(expected);
    expect(ids(streamWindow(entries, null, true).drawn)).toEqual(expected.reverse());
  });

  it('14 page three starts below the oldest drawn key after a page two insertion', () => {
    const history = Array.from({ length: 94 }, (_, i) => row(2 * (i + 1)));
    const entries = taskStream(null, history, 'all');
    const first = streamWindow(entries, null, true);
    const second = streamWindow(entries, first.next, true);
    expect(second.drawn).toHaveLength(60);
    const updated = taskStream(null, [...history, row(95), row(95)], 'all');
    const refreshed = streamWindow(updated, second.oldest, true);
    expect(refreshed.remaining).toBe(34);
    expect(refreshed.drawn).toHaveLength(61);
    const third = streamWindow(updated, refreshed.next, true);
    expect(third.remaining).toBe(4);
    expect(ids(third.drawn)).toEqual(ids(updated).reverse().slice(0, 91));
    expect(third.drawn[61].id).toBe('h:68:0');
  });
});

describe('Work marks (client#83, #84)', () => {
  it('10 Events only leaves three posts unread until All draws them', () => {
    const thread = doc(post(1, at(1)), post(2, at(2)), post(3, at(3)));
    const history = [row(5)];
    expect(readMark(thread, taskStream(thread, history, 'events'), at(0), me)).toBeNull();
    expect(readMark(thread, taskStream(thread, history, 'all'), at(0), me)).toBe(at(3));
  });

  it('11 all 45 stay counted until the last 15 are drawn', () => {
    const thread = doc(...Array.from({ length: 45 }, (_, i) => post(i + 1, at(i + 1))));
    const entries = taskStream(thread, [], 'all');
    const first = streamWindow(entries, null, true);
    expect(first.remaining).toBe(15);
    expect(readMark(thread, first.drawn, at(0), me)).toBeNull();
    const rest = streamWindow(entries, first.next, true);
    expect(readMark(thread, rest.drawn, at(0), me)).toBe(at(45));
  });

  it('16 no mark on a missing thread read', () => {
    expect(readMark(undefined, taskStream(null, [row(99)], 'all'), at(0), me)).toBeNull();
  });

  it('17 only events after a known mark are new, without advancing it', () => {
    const thread = doc(post(1, at(4), 'platform'), post(2, at(5), 'link'), post(3, at(6)));
    const all = taskStream(thread, [row(7, at(0)), row(8)], 'all');
    expect(ids(all.filter((entry) => isNew(entry, at(0))))).toEqual(['t:1', 'h:8:0']);
    expect(all.some((entry) => isNew(entry, null))).toBe(false);
    expect(readMark(thread, [], at(0), me)).toBe(at(5));
  });

  it('21 a later row cannot read through a post that arrives afterwards', () => {
    const thread = doc(post(1, at(5)));
    const history = [row(9, at(10))];
    const drawn = taskStream(thread, history, 'all');
    const mark = readMark(thread, drawn, at(0), me);
    expect(mark).toBe(at(5));
    const next = doc(post(1, at(5)), post(2, at(7)));
    expect(readMark(next, drawn, mark, me)).toBeNull();
    expect(readMark(next, taskStream(next, history, 'all'), mark, me)).toBe(at(7));
  });

  it('stops strictly before the earliest undrawn instant even when another post there is visible', () => {
    const first = '2026-12-30T20:10:05.120399Z';
    const tie = '2026-12-30T20:10:05.120400Z';
    const thread = doc(post(1, at(0)), post(2, first, 'witness'), post(3, tie), post(4, tie), post(5, at(20)));
    const drawn = taskStream(thread, [], 'all').filter((e) => e.id === 't:3');
    expect(readMark(thread, drawn, at(0), me)).toBe(first);
    expect(readMark(thread, drawn, first, me)).toBeNull();
    expect(readMark(thread, drawn, null, me)).toBeNull();
  });

  it('a missing or duplicate reply number cannot let one post count for another', () => {
    const broken = post(2, at(2));
    delete broken.meta.reply;
    const thread = doc(post(1, at(1)), broken);
    expect(taskStream(thread, [], 'all')).toHaveLength(2);
    expect(readMark(thread, taskStream(thread, [], 'all'), null, me)).toBeNull();
    const doubled = doc(post(1, at(1)), post(1, at(2)));
    expect(readMark(doubled, taskStream(doubled, [], 'all'), null, me)).toBeNull();
  });

  it('can mark a trunk or a matched line, never the later event', () => {
    const thread = doc(post(1, at(2), 'platform', 'review:2'), post(2, at(3)));
    thread.trunk = { path: 'trunk', meta: { posted_at: at(1), by_kind: 'platform' }, body: 'Task #199' };
    expect(readMark({ ...thread, replies: [] }, [], null, me)).toBe(at(1));
    expect(readMark(thread, taskStream(thread, [row(2)], 'events'), null, me)).toBe(at(2));
  });
});
