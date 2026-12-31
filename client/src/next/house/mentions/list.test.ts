import { describe, expect, it } from 'vitest';
import { offer, MEMBERS_NOT_LOADED, TASKS_NOT_LOADED, sessionsNotLoaded, TYPE_A_NUMBER, type Member, type Reads, type Sessions, type Where } from './list';

// screen:next-house's mention examples at the list's own reading
// (client#63, client#64, client#66, client#67). The house: Andrew
// (witness, folder andrew, writing), Lily, Scarlett and Mira; task 194
// open, Lily owning it, Scarlett on it, Mira not, Lily's coder its worker.

const lily: Member = { kind: 'resident', id: 'lily', name: 'Lily', handles: ['lily', 'Lily'] };
const scarlett: Member = { kind: 'resident', id: 'scarlett', name: 'Scarlett', handles: ['scarlett', 'Scarlett'] };
const mira: Member = { kind: 'resident', id: 'mira', name: 'Mira', handles: ['mira', 'Mira'] };
const andrew: Member = { kind: 'witness', id: 'andrew', name: 'Andrew', handles: ['Andrew', 'andrew'] };
const house = [lily, scarlett, mira, andrew];

const task194: Sessions = {
  residents: [
    { resident_id: 'lily', name: 'Lily' },
    { resident_id: 'scarlett', name: 'Scarlett' },
  ],
  worker: { resident_id: 'lily', name: "Lily's coder", state: 'working' },
};
const task19: Sessions = { residents: [{ resident_id: 'lily', name: 'Lily' }], worker: null };

const tasks = [
  { number: 19, title: 'Herons', opened_at: '2026-12-01T00:00:00Z' },
  { number: 190, title: 'Owls', opened_at: '2026-12-10T00:00:00Z' },
  { number: 194, title: 'Mentions', opened_at: '2026-12-15T00:00:00Z' },
];

const HOUSE: Where = { kind: 'house' };
const T194: Where = { kind: 'task', task: 194 };

const reads = (over: Partial<Reads> = {}): Reads => ({
  where: HOUSE,
  me: 'andrew',
  members: house,
  tasks,
  sessions: (n) => (n === 194 ? task194 : n === 19 ? task19 : null),
  ...over,
});

const inserts = (typed: string, over?: Partial<Reads>) => offer(typed, reads(over)).rows.map((r) => r.insert);

describe('in a house thread (client#63)', () => {
  it('(1) the start of a name offers that member', () => {
    expect(inserts('sc')).toEqual(['scarlett']);
  });

  it('(2) @a offers only @all, never the writer', () => {
    expect(inserts('a')).toEqual(['all']);
    expect(offer('', reads()).rows).toEqual([]);
  });

  it('(9) @T alone: members whose handle starts with t, then the line', () => {
    const o = offer('T', reads());
    expect(o.rows).toEqual([]);
    expect(o.lines).toEqual([TYPE_A_NUMBER]);
  });

  it('(10) @T19: its own rows, then the others newest first; a closed task is not there', () => {
    expect(inserts('T19')).toEqual(['T19', 'T19-lily', 'T194', 'T190']);
    const rows = offer('T19', reads()).rows;
    expect(rows.find((r) => r.insert === 'T194')?.who).toBe('Mentions');
  });

  it('(11) @T194: the task, each resident on it, its worker; Mira is not there', () => {
    expect(inserts('T194')).toEqual(['T194', 'T194-lily', 'T194-scarlett', 'T194-lily-coder']);
  });

  it('(12) @t194-s narrows to her alone, with a capital T', () => {
    expect(inserts('t194-s')).toEqual(['T194-scarlett']);
  });

  it('(13) a closed task offers nothing', () => {
    expect(inserts('T191')).toEqual([]);
  });

  it('(20) a released worker has no -coder row', () => {
    const released = { ...task194, worker: { ...task194.worker!, state: 'released' as const } };
    expect(inserts('T194', { sessions: (n) => (n === 194 ? released : null) })).toEqual(['T194', 'T194-lily', 'T194-scarlett']);
  });

  it('at most six other task numbers', () => {
    const many = Array.from({ length: 10 }, (_, i) => ({ number: 70 + i, title: 'T' + i, opened_at: '2026-12-0' + (i % 9) + 'T00:00:00Z' }));
    expect(inserts('T7', { tasks: many })).toHaveLength(6);
  });
});

describe("in task 194's thread (client#63, client#64)", () => {
  const here = (over: Partial<Reads> = {}) => reads({ where: T194, ...over });

  it('(14) @l: her session only, no round', () => {
    const rows = offer('l', here()).rows;
    expect(rows.map((r) => r.insert)).toEqual(['lily']);
    expect(rows[0].does).toBe('only her session on #194, no round');
  });

  it('(16) @m: Mira is not on the task, so nothing', () => {
    expect(offer('m', here()).rows).toEqual([]);
  });

  it('(17) @al: no @all in a task thread', () => {
    expect(offer('al', here()).rows).toEqual([]);
  });

  it("(18) @T alone: this task's own rows, the round first", () => {
    const rows = offer('T', here()).rows;
    expect(rows.map((r) => r.insert)).toEqual(['T194', 'T194-lily', 'T194-scarlett', 'T194-lily-coder']);
    expect(rows[0].does).toBe('a round');
    expect(offer('T', here()).lines).toEqual([]);
  });

  it("(19) @T19: example 10's rows, and 194's says it is a round here", () => {
    const rows = offer('T19', here()).rows;
    expect(rows.map((r) => r.insert)).toEqual(['T19', 'T19-lily', 'T194', 'T190']);
    expect(rows.find((r) => r.insert === 'T194')?.does).toBe('a round');
    expect(rows.find((r) => r.insert === 'T19')?.does).toBe('each of its sessions answers here once');
  });

  it('(22) the task closed and Ben joined: @l nothing, @b his name', () => {
    const ben: Member = { kind: 'witness', id: 'ben', name: 'Ben', handles: ['Ben', 'ben'] };
    const closed = here({ members: [...house, ben], tasks: tasks.filter((t) => t.number !== 194) });
    expect(offer('l', closed).rows).toEqual([]);
    expect(offer('b', closed).rows.map((r) => [r.insert, r.does])).toEqual([['Ben', 'witness, notified']]);
  });

  it('a witness is offered in a task thread, and notified', () => {
    const ben: Member = { kind: 'witness', id: 'ben', name: 'Ben', handles: ['Ben', 'ben'] };
    expect(offer('b', here({ members: [...house, ben] })).rows[0]).toMatchObject({ insert: 'Ben', does: 'witness, notified' });
  });
});

describe('not loaded (client#67)', () => {
  it('(24) the members not loaded: a line, nothing to choose', () => {
    const o = offer('sc', reads({ members: null }));
    expect(o.rows).toEqual([]);
    expect(o.lines).toEqual([MEMBERS_NOT_LOADED]);
  });

  it("(25) task 194's sessions not loaded: its own row and a line", () => {
    const o = offer('T194', reads({ sessions: () => null }));
    expect(o.rows.map((r) => r.insert)).toEqual(['T194']);
    expect(o.lines).toEqual([sessionsNotLoaded(194)]);
  });

  it('missing open tasks leave a line and matching witnesses in a task thread', () => {
    const ben: Member = { kind: 'witness', id: 'ben', name: 'Ben', handles: ['Ben', 'ben'] };
    const pending = reads({ where: T194, tasks: null, members: [...house, ben] });
    expect(offer('l', pending)).toEqual({ rows: [], lines: [TASKS_NOT_LOADED] });
    expect(offer('b', pending)).toEqual({ rows: [expect.objectContaining({ insert: 'Ben' })], lines: [TASKS_NOT_LOADED] });
  });

  it("in a task thread, its sessions not loaded: the witnesses, and a line", () => {
    const ben: Member = { kind: 'witness', id: 'ben', name: 'Ben', handles: ['Ben', 'ben'] };
    const o = offer('b', reads({ where: T194, members: [...house, ben], sessions: () => null }));
    expect(o.rows.map((r) => r.insert)).toEqual(['Ben']);
    expect(o.lines).toEqual([sessionsNotLoaded(194)]);
  });
});

describe('the handle a row inserts (client#66)', () => {
  it('(26) a witness named Scarlett: two rows, each saying it also names the other; an @T form needs no such line', () => {
    const scarlettW: Member = { kind: 'witness', id: 'sw', name: 'Scarlett', handles: ['Scarlett', 'scarlett'] };
    const withHer = { members: [...house, scarlettW] };
    const rows = offer('sc', reads(withHer)).rows;
    expect(rows.map((r) => r.insert)).toEqual(['scarlett', 'Scarlett']);
    expect(rows[0].also).toBe('also names Scarlett (witness)');
    expect(rows[1].also).toBe('also names Scarlett (resident)');
    const t = offer('T194-s', reads({ ...withHer, where: T194 })).rows;
    expect(t).toEqual([{ insert: 'T194-scarlett', who: 'Scarlett', does: 'only her session on #194, no round' }]);
  });

  it('(27) a witness named Mary Ann: her folder; one with no name: the house\'s name, which also names Lily', () => {
    const mary: Member = { kind: 'witness', id: 'mary', name: 'Mary Ann', handles: ['Mary Ann', 'mary-ann'] };
    const unnamed: Member = { kind: 'witness', id: 'lw', name: "Lily's witness", handles: ["Lily's witness"] };
    expect(offer('ma', reads({ members: [...house, mary] })).rows.map((r) => r.insert)).toEqual(['mary-ann']);
    const rows = offer("Lily'", reads({ members: [...house, unnamed] })).rows;
    expect(rows).toEqual([{ insert: "Lily's witness", who: "Lily's witness", does: 'witness, notified', also: 'also names Lily (resident)' }]);
  });

  it('(28) her slug first, so a rename leaves it naming her', () => {
    const lilian: Member = { ...lily, name: 'Lilian', handles: ['lily', 'Lilian'] };
    expect(offer('l', reads({ members: [lilian, scarlett, mira, andrew] })).rows.map((r) => [r.insert, r.who])).toEqual([['lily', 'Lilian']]);
  });

  it('a handle that names another member as well is not the one inserted when one that names her alone exists', () => {
    // A resident whose name another member also answers to: her slug names her alone.
    const lilyRose: Member = { kind: 'resident', id: 'lr', name: 'Lily', handles: ['lily-rose', 'Lily'] };
    const rows = offer('lily-r', reads({ members: [lily, lilyRose, andrew] })).rows;
    expect(rows.map((r) => r.insert)).toEqual(['lily-rose']);
  });
});
