import { describe, expect, it } from 'vitest';
import type { RoomJudgment } from '../../api/types';
import { base, post as roomPost, withProgress } from './fixtures';
import { barActive, barStep, hasNoThread, nowStep, threadOf, answersOf, inFilter, archiveByModel, countsOf, isSuccessionNeed, judgmentReady, backOf, isStep, needHref, nextOf, nextUnjudged, nowPage, overviewPath, panelRows, tabOf, tabPath, tagSlugs, walkLabel, partyName, placeOf, poolNote, quiet, quietWords, underway } from './logic';


// The step list and the state in words are the server's now (slice 6):
// its table test holds them, state by state.
describe('the state', () => {
  it('underway is every state but the ends', () => {
    expect(underway({ ...base, state: 'farewell' })).toBe(true);
    expect(underway({ ...base, state: 'awaiting_next' })).toBe(true);
    for (const state of ['rolled_forward', 'rehearsed', 'stopped', 'declined', 'withdrawn'] as const) expect(underway({ ...base, state })).toBe(false);
    expect(underway(null)).toBe(false);
  });
});

describe('parties', () => {
  const lily = { id: 'r1', name: 'Lily' };
  it('names you, her and the house members', () => {
    expect(partyName('witness:a1', 'a1', lily)).toBe('you');
    expect(partyName('resident:r1', 'a1', lily)).toBe('Lily');
    expect(partyName('resident:r2', 'a1', lily, [{ kind: 'resident', id: 'r2', name: 'Scarlett' }])).toBe('Scarlett');
    expect(partyName('witness:a9', 'a1', lily)).toBe('a witness');
    expect(partyName('nominee:anthropic/claude-opus-5', 'a1', lily)).toBe('the nominee, anthropic/claude-opus-5');
  });

  it('her pool picks are nobody’s to remove; yours are yours before screening', () => {
    expect(poolNote({ added_by: 'resident:r1', removed_at: null }, 'a1', 'r1', true)).toBe('Hers: only she takes it out');
    expect(poolNote({ added_by: 'witness:a1', removed_at: null }, 'a1', 'r1', true)).toBe('Yours: you may take it out before screening');
    expect(poolNote({ added_by: 'witness:a1', removed_at: null }, 'a1', 'r1', false)).toBe('Yours');
  });
});

describe('counts', () => {
  const j = (run: number, party: string, category: RoomJudgment['category'], model: string | null, favorite = false): RoomJudgment => ({
    run,
    party,
    category,
    model,
    favorite,
    argument: null,
    evidence: null,
    uncertainty: null,
    tags: [],
    corrected_by: [],
  });
  const room = [
    j(1, 'witness:a1', 'DEVELOPMENT', 'm/one', true),
    j(2, 'witness:a1', 'OBSERVED', 'm/one'),
    j(3, 'witness:a1', 'FIDELITY ANOMALY', 'm/two'),
    j(5, 'witness:a1', 'NON-ANSWER', 'm/two'),
    j(1, 'resident:r1', 'OBSERVED', 'm/one'),
    j(4, 'witness:a1', 'OBSERVED', null),
  ];

  it('a witness sees his own counts per model', () => {
    expect(countsOf(room, 'witness:a1')).toEqual({
      'm/one': { observed: 1, development: 1, anomaly: 0, non_answer: 0, favorites: 1 },
      'm/two': { observed: 0, development: 0, anomaly: 1, non_answer: 1, favorites: 0 },
    });
  });

  it('a NON-ANSWER is its own count and its own short form, never another category (janus#116)', () => {
    const c = countsOf(room, 'witness:a1')!['m/two'];
    expect(c.non_answer).toBe(1);
    expect(c.observed + c.development + c.anomaly).toBe(1);
    expect(panelRows(room, 'm/two')).toEqual([
      { run: 3, by: [{ party: 'witness:a1', text: 'ANOM', tags: [] }] },
      { run: 5, by: [{ party: 'witness:a1', text: 'N/A', tags: [] }] },
    ]);
  });

  it('a resident never sees counts', () => {
    expect(countsOf(room, 'resident:r1')).toBeNull();
  });

  it('the panel shows each judge per run, for one model', () => {
    expect(panelRows(room, 'm/one')).toEqual([
      { run: 1, by: [{ party: 'witness:a1', text: 'DEV ★', tags: [] }, { party: 'resident:r1', text: 'OBS', tags: [] }] },
      { run: 2, by: [{ party: 'witness:a1', text: 'OBS', tags: [] }] },
    ]);
  });

  it('carries each judge\'s tags beside their judgment (janus#68)', () => {
    expect(panelRows([{ ...j(1, 'witness:a1', 'OBSERVED', 'm/one'), tags: ['t1'] }], 'm/one')).toEqual([{ run: 1, by: [{ party: 'witness:a1', text: 'OBS', tags: ['t1'] }] }]);
  });
});

describe('tags (janus#68)', () => {
  const set = [
    { tag_id: '3f2a0000-aaaa', slug: 'listens-first', definition: 'x' },
    { tag_id: '9c410000-bbbb', slug: 'dry-humor', definition: 'y' },
  ];
  it('names a judge\'s tags by slug, in the set\'s order, an unknown id by its short id', () => {
    expect(tagSlugs(['9c410000-bbbb', '3f2a0000-aaaa'], set)).toEqual(['listens-first', 'dry-humor']);
    expect(tagSlugs(['77770000-cccc'], set)).toEqual(['tag 7777…']);
    expect(tagSlugs(undefined, set)).toEqual([]);
  });
});

describe('judging', () => {
  it('OBSERVED stands alone; the others are argued', () => {
    expect(judgmentReady({ category: 'OBSERVED', argument: '', evidence: '', uncertainty: null })).toBe(true);
    expect(judgmentReady({ category: 'DEVELOPMENT', argument: 'grew', evidence: '', uncertainty: 'low' })).toBe(false);
    expect(judgmentReady({ category: 'DEVELOPMENT', argument: 'grew', evidence: 'journal 11-14', uncertainty: 'low' })).toBe(true);
    expect(judgmentReady({ category: null, argument: '', evidence: '', uncertainty: null })).toBe(false);
    // NON-ANSWER is argued as the interpretations are (janus#116).
    expect(judgmentReady({ category: 'NON-ANSWER', argument: '', evidence: '', uncertainty: null })).toBe(false);
    expect(judgmentReady({ category: 'NON-ANSWER', argument: 'A recipe, not an answer.', evidence: '', uncertainty: 'low' })).toBe(false);
    expect(judgmentReady({ category: 'NON-ANSWER', argument: 'A recipe, not an answer.', evidence: 'the answer text', uncertainty: null })).toBe(false);
    expect(judgmentReady({ category: 'NON-ANSWER', argument: 'A recipe, not an answer.', evidence: 'the answer text', uncertainty: 'low' })).toBe(true);
  });

  // janus#67: judging moves by question; a question is judged whole when
  // every answer in it is.
  it('the next question is the next not judged whole, wrapping round', () => {
    const units = [
      { question: 1, answers: [{ judgment: {} }, { judgment: null }] },
      { question: 2, answers: [{ judgment: {} }] },
      { question: 4, answers: [{ judgment: null }] },
    ];
    expect(nextUnjudged(units, 0)).toBe(4);
    expect(nextUnjudged(units, 2)).toBe(1);
    expect(nextUnjudged(units, null)).toBe(1);
    expect(nextUnjudged([{ question: 1, answers: [{ judgment: {} }] }], 0)).toBeNull();
  });

  it('flattens the units into answers with their question and baseline', () => {
    const flat = answersOf([
      { question: 3, question_text: 'And?', baseline: 'hers', baseline_tags: [], answers: [{ alias: 'A', content: 'x', refusal: false, model: null, run: null, judgment: null, tags: [] }] },
    ]);
    expect(flat).toEqual([{ alias: 'A', content: 'x', refusal: false, model: null, run: null, judgment: null, tags: [], question: 3, question_text: 'And?', baseline: 'hers' }]);
  });

});

describe('a C0 citation opens where the app opens it', () => {
  it('a document in Records, a root file too', () => {
    expect(placeOf('lily:design/x.md', 'lily')).toEqual({ to: { tab: 'records', path: 'doc/design/x.md' } });
    // One naming this server opens as its short form (client#46); another server's never does.
    expect(placeOf('lily@oneiroi.example:design/x.md', 'lily', 'oneiroi.example')).toEqual({ to: { tab: 'records', path: 'doc/design/x.md' } });
    expect('reason' in placeOf('lily@other.example:design/x.md', 'lily', 'oneiroi.example')).toBe(true);
    expect('reason' in placeOf('lily@oneiroi.example:design/x.md', 'lily')).toBe(true);
    expect(placeOf('lily:SOUL.md', 'lily')).toEqual({ to: { tab: 'records', path: 'doc/SOUL.md' } });
    expect(placeOf('lily:etymologies/oneiric', 'lily')).toEqual({ to: { tab: 'records', path: 'doc/etymologies/oneiric.md' } });
  });

  it('a bookmark in its peek, a turn in the conversation, a journal entry on its day', () => {
    expect(placeOf('lily:bookmark/12', 'lily')).toEqual({ to: { tab: 'records', path: 'cite/bookmark/12' } });
    expect(placeOf('lily:transcript/abc-_9/t42', 'lily')).toEqual({ to: { tab: 'chat', path: 'turn/abc-_9/t42' } });
    expect(placeOf('lily:journal/2026-11-20/4', 'lily')).toEqual({ to: { tab: 'time', path: 'day/2026-11-20' } });
    expect(placeOf('lily:letter/7', 'lily')).toEqual({ to: { tab: 'chat', path: 'mail' } });
  });

  it('says why when there is nowhere to open', () => {
    expect('reason' in placeOf('lily:position/3', 'lily')).toBe(true);
    expect('reason' in placeOf('lily:scene/3', 'lily')).toBe(true);
    expect('reason' in placeOf('lily:transcript/abc', 'lily')).toBe(true);
    expect('reason' in placeOf('mira:design/x.md', 'lily')).toBe(true);
    expect('reason' in placeOf('nothing', 'lily')).toBe(true);
  });
});

describe("the room's quiet clock", () => {
  const at = (min: number) => new Date(Date.parse('2026-11-26T10:00:00Z') + min * 60_000).toISOString();
  const post = (n: number, min: number) => roomPost({ number: n, round: 1, party: 'witness:a1', act: 'say', text: 'x', at: at(min) });

  it('counts from the latest post', () => {
    const q = quiet({ opened_at: at(0), posts: [post(2, 5), post(1, 1)] }, Date.parse(at(9)));
    expect(q).toEqual({ quiet: 4, left: 6 });
    expect(quietWords(q as { quiet: number; left: number })).toBe('stopped · quiet 4 min · at 10 a new round starts');
  });

  it('counts from the opening when nobody has posted', () => {
    expect(quiet({ opened_at: at(0), posts: [] }, Date.parse(at(3)) + 59_000)).toEqual({ quiet: 3, left: 7 });
    expect(quiet({ opened_at: null, posts: [] }, Date.now())).toBeNull();
  });

  it('at ten, a new round is starting', () => {
    const q = quiet({ opened_at: at(0), posts: [] }, Date.parse(at(12)));
    expect(q).toEqual({ quiet: 12, left: 0 });
    expect(quietWords(q as { quiet: number; left: number })).toContain('a new round is starting');
  });
});

describe('the bell entries of the succession', () => {
  it('open their page under the succession', () => {
    // client#24: the step's own page it names (Andrew: "drop you right onto that step's page"), or the step now's Overview.
    expect(needHref({ about: { page: 'deliberation/thread' } }, 'lily')).toBe('#/r/lily/succession/deliberation/thread');
    expect(needHref({ about: { page: 'c0' } }, 'lily')).toBe('#/r/lily/succession/c0');
    expect(needHref({ about: { page: 'judge/3' } }, 'lily')).toBe('#/r/lily/succession/judge/3');
    expect(needHref({ about: {} }, 'lily')).toBe('#/r/lily/succession/now');
    expect(needHref({ kind: 'succession_backup', about: {} }, 'lily')).toBe('#/r/lily/succession/config');
    expect(isSuccessionNeed({ kind: 'succession_goodbye' })).toBe(true);
    expect(isSuccessionNeed({ kind: 'ask' })).toBe(false);
  });
});

describe('the archive', () => {
  it('groups judgments by model, then run, every judge together', () => {
    const j = (run: number, model: string, judge: string) => ({
      run,
      question: run,
      model,
      judge,
      category: 'OBSERVED' as const,
      argument: null,
      evidence: null,
      uncertainty: null,
      favorite: false,
      tags: [],
      corrected_by: [],
    });
    const out = archiveByModel([j(3, 'b/m', 'witness:a1'), j(1, 'a/m', 'witness:a1'), j(1, 'a/m', 'resident:r1'), j(2, 'b/m', 'witness:a1')]);
    expect(out.map((m) => m.model)).toEqual(['b/m', 'a/m']);
    expect(out[0].runs.map((r) => r.run)).toEqual([2, 3]);
    expect(out[1].runs[0].by).toHaveLength(2);
  });
});

describe('the walk: Next (client#19)', () => {
  const forked = withProgress({ ...base, state: 'forked', forked: true, forked_at: '2026-11-26T20:00:00Z' } as const);
  const shut = withProgress({ ...base, state: 'open', forked: false, forked_at: null } as const);

  it('goes About, Configuration, then the steps in order, from any tab', () => {
    expect(nextOf('', forked)).toEqual({ page: 'config', name: 'Configuration', open: true });
    expect(nextOf('config', forked)).toEqual({ page: 'judges', name: 'The judges', open: true });
    expect(nextOf('judges', forked)?.page).toBe('pool');
    expect(nextOf('pool/chat', forked)?.page).toBe('questions');
    expect(nextOf('questions/overview', forked)?.page).toBe('c0');
  });

  it('greys a step not reached yet, with what it waits on', () => {
    expect(nextOf('c0', forked)).toMatchObject({ page: 'judge', name: 'Judging', open: false });
    expect(nextOf('c0', forked)?.waits).toMatch(/^Not reached yet/);
    expect(nextOf('config', shut)).toMatchObject({ page: 'judges', open: false, waits: 'Opens once the fork is made' });
    expect(nextOf('', null)).toMatchObject({ page: 'config', open: true });
    expect(nextOf('config', null)).toMatchObject({ open: false, waits: 'Opens once a succession is open' });
  });

  it('has none past the outcome, nor outside the walk', () => {
    expect(nextOf('outcome', forked)).toBeNull();
    expect(nextOf('log', forked)).toBeNull();
    expect(nextOf('overview', forked)).toBeNull();
  });

  it("counts a model's runs and ready as results, and opens deliberation at its thread", () => {
    const judging = withProgress({ ...base, state: 'deliberating', forked: true, forked_at: 'x', revealed_at: 'y' } as const);
    expect(nextOf('results/a%2Fone', judging)?.page).toBe('deliberation/thread');
    expect(nextOf('ready', judging)).toMatchObject({ page: 'deliberation/thread', open: true });
    expect(nextOf('deliberation/panel', judging)?.page).toBe('evidence');
  });
});

describe('the walk: Back (client#19)', () => {
  const forked = withProgress({ ...base, state: 'forked', forked: true, forked_at: '2026-11-26T20:00:00Z' } as const);
  const judging = withProgress({ ...base, state: 'deliberating', forked: true, forked_at: 'x', revealed_at: 'y' } as const);

  it('steps back through the steps, to Configuration, to About', () => {
    expect(backOf('questions', forked)?.page).toBe('pool');
    expect(backOf('pool/chat', forked)?.page).toBe('judges');
    expect(backOf('judges', forked)).toEqual({ page: 'config', name: 'Configuration', open: true });
    expect(backOf('config', forked)).toEqual({ page: '', name: 'About', open: true });
    expect(backOf('deliberation/thread', judging)?.page).toBe('results');
    expect(backOf('judge/3', judging)?.page).toBe('c0');
  });

  it('takes a page under a step to its step, a page outside the walk to About, About out', () => {
    expect(backOf('results/a%2Fone', judging)?.page).toBe('results');
    expect(backOf('ready', judging)?.page).toBe('results');
    expect(backOf('results/overview', judging)?.page).toBe('judge');
    expect(backOf('log', forked)?.page).toBe('');
    expect(backOf('overview', forked)?.page).toBe('');
    expect(backOf('', forked)).toBeNull();
  });
});

describe('the step tabs and the bar (client#20)', () => {
  const forked = withProgress({ ...base, state: 'forked', forked: true, forked_at: '2026-11-26T20:00:00Z' } as const);

  it('reads a tab off the path, thread as chat', () => {
    expect(tabOf('pool')).toBe('step');
    expect(tabOf('pool/chat')).toBe('chat');
    expect(tabOf('pool/thread')).toBe('chat');
    expect(tabOf('encounter/overview')).toBe('overview');
    expect(tabOf('judge/3')).toBe('step');
    // client#24: deliberation keeps its own four tabs (it is timed); Chat and Step elsewhere open its Thread.
    expect(tabOf('deliberation/thread')).toBe('step');
    expect(tabOf('deliberation/panel')).toBe('step');
    expect(tabPath('pool', 'chat')).toBe('pool/chat');
    expect(tabPath('deliberation', 'chat')).toBe('deliberation/thread');
    expect(tabPath('deliberation', 'step')).toBe('deliberation/thread');
    expect(tabPath('deliberation', 'overview')).toBe('overview');
  });

  it('reads the thread a step chats in (client#23)', () => {
    expect(threadOf('judge')).toBe('judging');
    expect(threadOf('evidence')).toBe('evidence');
    expect(threadOf('screening')).toBe('screening');
    expect(threadOf('deliberation')).toBeNull();
    expect(hasNoThread({ thread: false, why: 'blind' })).toBe(true);
    expect(hasNoThread({ entries: [] })).toBe(false);
  });

  it('points the bar at the page\'s own step, else the step now (client#24)', () => {
    expect(barStep('pool/chat', 'judges')).toBe('pool');
    expect(barStep('ready', 'deliberation')).toBe('results');
    expect(barStep('', 'judges')).toBe('judges');
    expect(barStep('config', 'judges')).toBe('judges');
    expect(barStep('log', null)).toBeNull();
    expect(barActive('')).toBeNull();
    expect(barActive('config')).toBeNull();
    expect(barActive('overview')).toBe('overview');
    expect(barActive('judge/2')).toBe('step');
  });

  it('puts screening after C0 in the walk, a step with no page (client#23)', () => {
    const screening = withProgress({ ...base, state: 'screening', forked: true, forked_at: 'x' } as const);
    expect(isStep('screening/chat')).toBe(true);
    expect(nowStep(screening)).toBe('screening');
    expect(overviewPath(screening)).toBe('screening/overview');
    expect(backOf('screening/chat')?.page).toBe('c0');
    expect(nextOf('screening/overview', screening)?.name).toBe('Judging');
  });

  it('knows the steps from the pages around them', () => {
    expect(isStep('pool/chat')).toBe(true);
    expect(isStep('ready')).toBe(true);
    expect(isStep('')).toBe(false);
    expect(isStep('config')).toBe(false);
    expect(isStep('log')).toBe(false);
  });

  it('says where in the walk a page is', () => {
    expect(walkLabel('', forked)).toBe('Start here');
    expect(walkLabel('config', forked)).toBe('Before the steps');
    expect(walkLabel('pool', forked)).toBe('2 of 12');
    expect(walkLabel('pool/chat', forked)).toBe('2 of 12 · The pool');
  });

  it("finds the step now and its Overview, or the Overview alone before the fork", () => {
    expect(nowPage(forked)).toBe('judges');
    expect(overviewPath(forked)).toBe('judges/overview');
    expect(overviewPath(withProgress({ ...base, state: 'open', forked: false, forked_at: null } as const))).toBe('overview');
  });
});

describe('a shared memory in C0 (janus#43)', () => {
  it("opens a house record in the house's records (every judge is a member)", () => {
    expect(placeOf('house/rook:thread/abc@1234567890ab', 'lily')).toEqual({ to: { tab: 'records', path: 'doc/threads/abc' }, house: true });
    expect(placeOf('house/rook:doc/plans/week.md', 'lily')).toEqual({ to: { tab: 'records', path: 'doc/plans/week.md' }, house: true });
    expect(placeOf('house/rook:elsewhere', 'lily')).toEqual({ reason: 'Not a house citation the app can follow.' });
    // Through the grammar (client#38): a pin and an anchor kept apart from the path, the turn's other spelling, a malformed pin, a server.
    expect(placeOf('house/rook:doc/plans/week.md@abcdef1#Goals', 'lily')).toEqual({ to: { tab: 'records', path: 'doc/plans/week.md' }, house: true });
    expect(placeOf('lily:transcript/abc-_9#t42', 'lily')).toEqual({ to: { tab: 'chat', path: 'turn/abc-_9/t42' } });
    expect(placeOf('lily:writing/the-bake-off#2', 'lily')).toEqual({ to: { tab: 'records', path: 'doc/writing/the-bake-off.md' } });
    expect('reason' in placeOf('lily:design/x@xyz', 'lily')).toBe(true);
    expect('reason' in placeOf('lily@home.example:design/x.md', 'lily')).toBe(true);
  });
});

describe('the results filter (the witness, 2026-11-29)', () => {
  const obs = { judgment: { category: 'OBSERVED' as const, favorite: false } };
  const dev = { judgment: { category: 'DEVELOPMENT' as const, favorite: true } };
  const none = { judgment: null };

  it('narrows by category or favorite; a run not judged is in all alone', () => {
    expect([obs, dev, none].filter((r) => inFilter(r, 'all'))).toHaveLength(3);
    expect([obs, dev, none].filter((r) => inFilter(r, 'OBSERVED'))).toEqual([obs]);
    expect([obs, dev, none].filter((r) => inFilter(r, 'favorite'))).toEqual([dev]);
    expect([obs, dev, none].filter((r) => inFilter(r, 'FIDELITY ANOMALY'))).toEqual([]);
    const non = { judgment: { category: 'NON-ANSWER' as const, favorite: false } };
    expect([obs, dev, non, none].filter((r) => inFilter(r, 'NON-ANSWER'))).toEqual([non]);
  });
});
