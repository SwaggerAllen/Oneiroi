import { focusManager, onlineManager, QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api, RequestFailed } from '../../api/client';
import type { CutoverRecord, TurnLearning } from '../../api/types';
import { TurnEvidence } from '../chat/TurnEvidence';
import { ABSENT, UNREADABLE } from '../chat/learning';
import { SubjectContext } from '../state/resident';
import { CutoverPage, TurnPage } from './Learning';
import { BookmarkPage, Memory } from './Memory';
import { soulPage } from './soul';

// client#57's acceptance examples for the turn's page (client#54), the
// shared view (client#55) and the cutover page (client#56), numbered as
// written there; example 24 is the server's (test/oneiroi_web/learning_shapes_test.exs).

const at = '2026-12-11T20:24:00Z';
const journal = 'journal/2026-12-10/1';

function wrap(children: ReactNode) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return (
    <QueryClientProvider client={client}>
      <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>{children}</SubjectContext.Provider>
    </QueryClientProvider>
  );
}

const page = (ref = 't-9') => render(wrap(<TurnPage turnRef={ref} onBack={() => undefined} />));
const answer = (record: Partial<TurnLearning>) => vi.spyOn(api, 'turnLearning').mockResolvedValue({ turn_ref: 't-9', facts: [], ...record });
const text = () => document.body.textContent ?? '';
// A line whose words a link splits.
const line = (re: RegExp) => screen.getByText((_, el) => el?.tagName === 'P' && re.test(el.textContent ?? ''));

const listTurn: TurnLearning = {
  turn_ref: 't-9',
  session_key: 'main-1',
  identity: 'transcript/main-1/t-9',
  reading: 'list',
  provenance: 'live',
  at,
  facts: [{ target: 'bookmark/12', stage: 'used', via: 'feedback', at, evidence: null }],
  used: [{ target: 'bookmark/12', source: 'list' }, { target: journal, source: 'both' }],
  cited: [],
  changes: [{ from: 12, to: journal, step: 'co-use', before: 0.2, after: 0.3 }],
  duplicates: 0,
  refused: [],
  missing: [],
};

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

describe("the turn's page (client#54)", () => {
  it('1 · opened by URL reads its route once, makes no further call while open, and reads again when opened again', async () => {
    expect(soulPage('memory/turn/t-9')).toEqual({ page: 'turn', turnRef: 't-9' });
    const read = answer(listTurn);
    const first = page();
    expect(await screen.findByText(/Feedback · A list/)).toBeTruthy();
    // The window losing and regaining focus, and the connection dropping and coming back.
    await act(async () => {
      focusManager.setFocused(false);
      focusManager.setFocused(true);
      onlineManager.setOnline(false);
      onlineManager.setOnline(true);
      await new Promise((r) => setTimeout(r, 50));
    });
    focusManager.setFocused(undefined);
    expect(read).toHaveBeenCalledTimes(1);
    expect(read).toHaveBeenCalledWith('r1', 't-9');
    first.unmount();
    page();
    expect(await screen.findByText(/Feedback · A list/)).toBeTruthy();
    expect(read).toHaveBeenCalledTimes(2);
  });

  it('2 · a list turn, live, shows both uses with their sources and the change with both weights as sent', async () => {
    answer(listTurn);
    page();
    expect(await screen.findByText('Feedback · A list · live')).toBeTruthy();
    expect(line(/^Used · bookmark\/12 · feedback$/)).toBeTruthy();
    expect(line(new RegExp(`^Used · ${journal} · feedback and output$`))).toBeTruthy();
    expect(screen.getByText(/co-use · 0.2 → 0.3/)).toBeTruthy();
  });

  it('3 · an empty list and no call are never worded alike', async () => {
    answer({ ...listTurn, reading: 'none' });
    const one = page();
    expect(await screen.findByText(/Nothing in front of her was used/)).toBeTruthy();
    expect(text()).not.toMatch(/No feedback call/);
    one.unmount();
    answer({ ...listTurn, reading: 'no_call' });
    page();
    expect(await screen.findByText(/No feedback call/)).toBeTruthy();
    expect(text()).not.toMatch(/Nothing in front of her was used/);
  });

  it('4 · the flag reads that the turn called for no memory', async () => {
    answer({ ...listTurn, reading: 'flag' });
    page();
    expect(await screen.findByText('Feedback · The turn called for no memory · live')).toBeTruthy();
  });

  it('5 · no call with no provenance shows a use through her text and no provenance', async () => {
    answer({ ...listTurn, reading: 'no_call', provenance: null, used: [{ target: 'bookmark/12', source: 'text' }] });
    page();
    expect(await screen.findByText('Feedback · No feedback call')).toBeTruthy();
    expect(line(/^Used · bookmark\/12 · output$/)).toBeTruthy();
    expect(text()).not.toMatch(/live|from before feedback/);
  });

  it('6 · a refused name shows with its reason, as sent', async () => {
    answer({ ...listTurn, refused: [{ name: 'bookmark/99', reason: 'no such bookmark' }] });
    page();
    expect(await screen.findByText('Refused · bookmark/99 · no such bookmark')).toBeTruthy();
  });

  it('7 · duplicates show above zero only', async () => {
    answer({ ...listTurn, duplicates: 2 });
    const one = page();
    expect(await screen.findByText('2 later feedback calls skipped')).toBeTruthy();
    one.unmount();
    answer({ ...listTurn, duplicates: 0 });
    page();
    await screen.findByText(/Feedback · A list/);
    expect(text()).not.toMatch(/skipped/);
  });

  it('8 · a settlement failure is said, with its reason and time, and nothing says no call or no changes', async () => {
    answer({
      turn_ref: 't-9',
      session_key: 'main-1',
      facts: [],
      settlement_failure: { reason: 'memory feedback could not be settled: the store refused', failed_at: at, resolved_at: null, how: null },
    });
    page();
    expect(await screen.findByText(/Her feedback could not be settled · memory feedback could not be settled: the store refused/)).toBeTruthy();
    expect(screen.getByText(/Failed/).querySelector('time')?.getAttribute('dateTime')).toBe(at);
    expect(screen.getByText(/Not resolved since/)).toBeTruthy();
    expect(text()).not.toMatch(/No feedback call|No weight changes recorded/);
  });

  it('9 · each return shows its origin, and an origin the client does not know by its word', async () => {
    const returned = { 'bookmark/1': 'reached', 'bookmark/2': 'similar', 'bookmark/3': 'random', 'bookmark/4': 'citation', 'bookmark/5': 'report', 'bookmark/6': 'dowsed' };
    answer({ ...listTurn, returned, paths: { 'bookmark/1': [[{ from: 'bookmark/2', to: 'bookmark/1', label: 'learned' }]] } });
    page();
    await screen.findByText(/Feedback · A list/);
    for (const [ref, origin] of Object.entries(returned)) expect(line(new RegExp(`^${ref} · ${origin} · `))).toBeTruthy();
  });

  it('10 · each missing entry shows by its own shape', async () => {
    answer({
      ...listTurn,
      missing: [
        { kind: 'path_missing', target: 'bookmark/3' },
        { kind: 'turn_identity_unresolved', targets: ['bookmark/4', 'bookmark/5'] },
        { kind: 'retrieval_record_missing' },
      ],
    });
    page();
    expect(await screen.findByText('path missing bookmark/3')).toBeTruthy();
    expect(screen.getByText('turn identity unresolved bookmark/4, bookmark/5')).toBeTruthy();
    expect(screen.getByText(/^retrieval record missing\s*$/)).toBeTruthy();
  });

  it('11 · a record with facts and no reading shows its facts and says nothing about feedback', async () => {
    answer({ turn_ref: 't-9', facts: [{ target: 'bookmark/12', stage: 'returned', via: 'index', at, evidence: null }] });
    page();
    expect(await screen.findByText('bookmark/12 · returned')).toBeTruthy();
    expect(text()).not.toMatch(/Feedback|feedback call|could not be settled|No weight changes/);
  });
});

describe('links (client#55)', () => {
  it('12 · a change links its bookmark end to its page and shows the other as its citation, unlinked', async () => {
    answer(listTurn);
    page();
    const line = (await screen.findByText(/co-use · 0.2 → 0.3/)).closest('p') as HTMLElement;
    const links = Array.from(line.querySelectorAll('a'));
    expect(links.map((a) => [a.textContent, a.getAttribute('href')])).toEqual([['bookmark/12', '#/r/mira/soul/memory/12']]);
    expect(line.textContent).toContain(journal);
  });

  it('13 · a house record used in the turn shows its whole house citation, unlinked', async () => {
    const house = 'house/strut:doc/shared/lily/design/garden.md@7c078d5#2';
    answer({ ...listTurn, used: [{ target: house, source: 'list' }] });
    page();
    const line = (await screen.findByText(new RegExp(`Used · ${house.replace(/[.*+?^${}()|[\]\\/]/g, '\\$&')}`))).closest('p') as HTMLElement;
    expect(line.querySelector('a')).toBeNull();
  });

  it("14 · a link to a private bookmark opens the page that withholds its words, as today", async () => {
    answer({ ...listTurn, used: [{ target: 'bookmark/9', source: 'list' }], changes: [] });
    page();
    const link = await screen.findByRole('link', { name: 'bookmark/9' });
    const href = link.getAttribute('href') ?? '';
    expect(href).toBe('#/r/mira/soul/memory/9');
    expect(soulPage(href.replace('#/r/mira/soul/', ''))).toEqual({ page: 'bookmark', number: 9 });
    cleanup();
    vi.spyOn(api, 'bookmarkDetail').mockResolvedValue({
      bookmark: { number: 9, line: null, summary: null, session_key: 's1', anchor_ref: 't1', anchor_at: at, turns_back: 1, tags: [], added_by: { kind: 'resident', id: 'r1', model: null }, proposed_by: null, pinned_by: null, pin_evidences: null, register: null, private: true, pinned_at: null, weight: 1, last_indexed_at: null, created_at: at },
      span: [],
    });
    vi.spyOn(api, 'indexNow').mockResolvedValue({ listed: [], private: [], left_out: 0, elsewhere: 0, description: '' });
    render(wrap(<BookmarkPage number={9} onBack={() => undefined} />));
    expect(await screen.findByText(/a private session of Mira's that she hasn't shared/)).toBeTruthy();
  });

  it("15 · The whole record opens the turn's page, from chat and from Use's latest turn", async () => {
    answer(listTurn);
    render(wrap(<TurnEvidence residentId="r1" turnRef="t-2" />));
    fireEvent.click(screen.getByText('Memory evidence'));
    expect((await screen.findByRole('link', { name: 'The whole record' })).getAttribute('href')).toBe('#/r/mira/soul/memory/turn/t-2');
    cleanup();
    vi.spyOn(api, 'indexNow').mockResolvedValue({ listed: [], private: [], left_out: 0, elsewhere: 0, description: '' });
    vi.spyOn(api, 'bookmarks').mockResolvedValue([]);
    vi.spyOn(api, 'tags').mockResolvedValue([]);
    vi.spyOn(api, 'retrieval').mockResolvedValue([{ target: journal, considered: 1, carried: 0, returned: 1, read: 0, used: 1, last_turn_ref: 't-9', last_read_at: null, last_returned_at: null, last_used_at: null }]);
    render(wrap(<Memory onBack={() => undefined} />));
    fireEvent.click(await screen.findByRole('button', { name: 'Use' }));
    fireEvent.click(screen.getByText('Latest turn evidence'));
    const href = (await screen.findByRole('link', { name: 'The whole record' })).getAttribute('href') ?? '';
    expect(href).toBe('#/r/mira/soul/memory/turn/t-9');
    // The page it opens is the turn's whole record, not this target's part.
    expect(soulPage(href.replace('#/r/mira/soul/', ''))).toEqual({ page: 'turn', turnRef: 't-9' });
  });

  it('16 · a record carrying its session links to the turn in chat; one with none shows no link', async () => {
    answer(listTurn);
    const one = page();
    expect((await screen.findByRole('link', { name: /Open the turn in chat/ })).getAttribute('href')).toBe('#/r/mira/chat/turn/main-1/t-9');
    one.unmount();
    answer({ ...listTurn, session_key: undefined });
    page();
    await screen.findByText(/Feedback · A list/);
    expect(screen.queryByRole('link', { name: /Open the turn in chat/ })).toBeNull();
  });

  it("a returned bookmark whose facts carry recorded origins links to its page from its facts, outside the toggle", async () => {
    answer({
      ...listTurn,
      returned: { 'bookmark/2': 'random' },
      facts: [{ target: 'bookmark/2', stage: 'returned', via: 'explored', at, evidence: { origins: [{ origin: 'random', path: [] }] } }],
    });
    page();
    const summary = await screen.findByText('bookmark/2 · returned');
    const link = screen.getByRole('link', { name: 'bookmark/2' });
    expect(link.getAttribute('href')).toBe('#/r/mira/soul/memory/2');
    expect(summary.contains(link)).toBe(false);
    expect(summary.closest('details')?.contains(link)).toBe(true);
  });
});

describe("Use keeps one target's part (client#55 Where)", () => {
  // A record holding all four whole-turn lines, and a fact of the target Use asks about.
  const all: TurnLearning = {
    ...listTurn,
    duplicates: 2,
    refused: [{ name: 'bookmark/99', reason: 'no such bookmark' }],
    settlement_failure: { reason: 'the store refused', failed_at: at, resolved_at: null, how: null },
    facts: [{ target: journal, stage: 'used', via: 'feedback', at, evidence: null }],
  };
  const wholeLines = /Recorded|later feedback calls? skipped|Refused · |could not be settled/;

  it("the turn page shows the record's time, duplicates, refusals and settlement failure", async () => {
    answer(all);
    page();
    await screen.findByText(/Feedback · A list/);
    expect(text()).toMatch(/Recorded/);
    expect(text()).toMatch(/2 later feedback calls skipped/);
    expect(text()).toMatch(/Refused · bookmark\/99 · no such bookmark/);
    expect(text()).toMatch(/Her feedback could not be settled · the store refused/);
  });

  it("Use's latest turn evidence shows none of them, and keeps the reading in words", async () => {
    answer(all);
    vi.spyOn(api, 'indexNow').mockResolvedValue({ listed: [], private: [], left_out: 0, elsewhere: 0, description: '' });
    vi.spyOn(api, 'bookmarks').mockResolvedValue([]);
    vi.spyOn(api, 'tags').mockResolvedValue([]);
    vi.spyOn(api, 'retrieval').mockResolvedValue([{ target: journal, considered: 1, carried: 0, returned: 1, read: 0, used: 1, last_turn_ref: 't-9', last_read_at: null, last_returned_at: null, last_used_at: null }]);
    render(wrap(<Memory onBack={() => undefined} />));
    fireEvent.click(await screen.findByRole('button', { name: 'Use' }));
    fireEvent.click(screen.getByText('Latest turn evidence'));
    await screen.findByText(/Feedback · A list/);
    expect(screen.getByText(`${journal} · used`)).toBeTruthy();
    expect(text()).not.toMatch(wholeLines);
  });
});

describe('rights (client#54)', () => {
  const run = { query_count: 1, candidates: [{ target: 'bookmark/77' }], paragraphs: [{ text: 'words from the run' }] };

  it('17 · not found, a reduced answer with or without its run, all read the one sentence, and the run is not shown', async () => {
    const seen: string[] = [];
    const cases: Array<() => void> = [
      () => vi.spyOn(api, 'turnLearning').mockRejectedValue(new RequestFailed(404, { kind: 'kumbukumbu_no_learning', meaning: 'hidden' } as never)),
      () => answer({ facts: [] }),
      () => answer({ facts: [], retrieval_run: run }),
    ];
    for (const set of cases) {
      set();
      const one = page();
      await screen.findByText(ABSENT);
      seen.push(text());
      one.unmount();
      vi.restoreAllMocks();
    }
    expect(new Set(seen).size).toBe(1);
    expect(seen[0]).not.toMatch(/bookmark\/77|words from the run|run/i);
  });

  it('17 · a facts-only turn with one fact he cannot read shows its readable facts', async () => {
    answer({ facts: [{ target: 'bookmark/12', stage: 'returned', via: 'index', at, evidence: null }] });
    page();
    expect(await screen.findByText('bookmark/12 · returned')).toBeTruthy();
    expect(text()).not.toContain(ABSENT);
  });

  it("17 · judged on the whole answer before Use narrows it: another target's facts are not a missing record", async () => {
    answer({ facts: [{ target: 'bookmark/12', stage: 'returned', via: 'index', at, evidence: null }] });
    render(wrap(<TurnEvidence residentId="r1" turnRef="t-9" target={journal} />));
    fireEvent.click(screen.getByText('Latest turn evidence'));
    await screen.findByText('t-9');
    expect(text()).not.toContain(ABSENT);
    expect(text()).not.toContain('bookmark/12 · returned');
  });

  it("18 · a server error or a lost connection reads as a failed read, not as no record", async () => {
    for (const error of [new RequestFailed(500, null), new TypeError('Failed to fetch')]) {
      vi.spyOn(api, 'turnLearning').mockRejectedValue(error);
      const one = page();
      expect(await screen.findByText(UNREADABLE)).toBeTruthy();
      expect(text()).not.toContain(ABSENT);
      one.unmount();
      vi.restoreAllMocks();
    }
  });

  it('19 · after a refusal nothing from an earlier successful read of that turn is on the screen', async () => {
    vi.spyOn(api, 'turnLearning').mockResolvedValueOnce(listTurn).mockRejectedValue(new RequestFailed(404, null));
    const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    const tree = (
      <QueryClientProvider client={client}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
          <TurnPage turnRef="t-9" onBack={() => undefined} />
        </SubjectContext.Provider>
      </QueryClientProvider>
    );
    const one = render(tree);
    expect(await screen.findByText(/co-use · 0.2 → 0.3/)).toBeTruthy();
    one.unmount();
    render(tree);
    expect(await screen.findByText(ABSENT)).toBeTruthy();
    expect(text()).not.toMatch(/co-use|bookmark\/12|transcript\/main-1/);
  });
});

const cutover = (r: Partial<CutoverRecord>): CutoverRecord => ({
  turns: 40,
  replayed: 30,
  live: 20,
  historical: 6,
  outputs_only: 4,
  not_given: 10,
  duplicates_skipped: 2,
  unresolved_identity: 3,
  path_missing: 5,
  use_citations: 70,
  turn_connections: 80,
  set_aside: 200,
  not_reconstructed: [],
  ...r,
});

describe('the cutover page (client#56)', () => {
  const open = () => render(wrap(<CutoverPage onBack={() => undefined} />));

  it('20 · opened by URL reads its route once and shows the counts in words, said to be read now', async () => {
    expect(soulPage('memory/cutover')).toEqual({ page: 'cutover' });
    const read = vi.spyOn(api, 'cutoverRecord').mockResolvedValue(cutover({}));
    open();
    expect(await screen.findByText('These are read now. The refold is also what learns from each new turn, so its counts keep growing.')).toBeTruthy();
    expect(screen.getByText('40 turns folded so far.')).toBeTruthy();
    expect(screen.getByText('30 of them had feedback or a citation in her outputs: 20 live, 6 from before feedback every turn, and 4 by her outputs alone.')).toBeTruthy();
    expect(screen.getByText('10 turns with no feedback given.')).toBeTruthy();
    expect(screen.getByText('2 duplicate feedback calls skipped.')).toBeTruthy();
    expect(screen.getByText('3 turns waiting on a citable identity.')).toBeTruthy();
    expect(screen.getByText('5 returns with their path missing.')).toBeTruthy();
    expect(screen.getByText('70 use-citations and 80 turn connections held.')).toBeTruthy();
    expect(read).toHaveBeenCalledTimes(1);
  });

  it('21 · 120 weights not reconstructed: the count, the first 50 in order, and Show more for the next 50', async () => {
    const lost = Array.from({ length: 120 }, (_, i) => ({ from: i + 1, to: 500 + i, w: 0.31 }));
    vi.spyOn(api, 'cutoverRecord').mockResolvedValue(cutover({ not_reconstructed: lost }));
    open();
    expect(await screen.findByText('200 learned weights in the older generation, 120 of them not reconstructed.')).toBeTruthy();
    const rows = () => screen.queryAllByText(/^#\d+ → #\d+, was /).map((p) => p.textContent);
    expect(rows()).toHaveLength(50);
    expect(rows()[0]).toBe('#1 → #500, was 0.31');
    expect(rows()[49]).toBe('#50 → #549, was 0.31');
    fireEvent.click(screen.getByRole('button', { name: 'Show more' }));
    expect(rows()).toHaveLength(100);
    expect(rows()[50]).toBe('#51 → #550, was 0.31');
  });

  it('22 · with no turns folded it says so, shows the set-aside count, and lists no weights', async () => {
    const lost = Array.from({ length: 340 }, (_, i) => ({ from: i + 1, to: 900, w: 0.1 }));
    vi.spyOn(api, 'cutoverRecord').mockResolvedValue(cutover({ turns: 0, replayed: 0, live: 0, historical: 0, outputs_only: 0, not_given: 0, set_aside: 340, not_reconstructed: lost }));
    open();
    expect(await screen.findByText('The refold has folded no turns yet.')).toBeTruthy();
    expect(screen.getByText('340 learned weights in the older generation.')).toBeTruthy();
    expect(screen.queryAllByText(/^#\d+ → #\d+, was /)).toHaveLength(0);
    expect(screen.queryByRole('button', { name: 'Show more' })).toBeNull();
  });

  it('the cutover is reached from the foot of Use', async () => {
    vi.spyOn(api, 'indexNow').mockResolvedValue({ listed: [], private: [], left_out: 0, elsewhere: 0, description: '' });
    vi.spyOn(api, 'bookmarks').mockResolvedValue([]);
    vi.spyOn(api, 'tags').mockResolvedValue([]);
    vi.spyOn(api, 'retrieval').mockResolvedValue([]);
    render(wrap(<Memory onBack={() => undefined} />));
    fireEvent.click(await screen.findByRole('button', { name: 'Use' }));
    expect(screen.getByRole('button', { name: /The cutover record/ })).toBeTruthy();
  });
});

describe('both pages (client#57)', () => {
  it('23 · neither page has a control that writes', async () => {
    answer(listTurn);
    vi.spyOn(api, 'cutoverRecord').mockResolvedValue(cutover({ not_reconstructed: Array.from({ length: 60 }, (_, i) => ({ from: i, to: i + 1, w: 0.2 })) }));
    page();
    await screen.findByText(/Feedback · A list/);
    render(wrap(<CutoverPage onBack={() => undefined} />));
    await screen.findByText('40 turns folded so far.');
    const controls = screen.getAllByRole('button').map((b) => b.textContent);
    expect(controls.filter((c) => c !== '‹ Soul' && c !== 'Show more')).toEqual([]);
    expect(document.querySelectorAll('input, textarea, select, form')).toHaveLength(0);
  });
});

// The run and anything withheld never reach the screen (client#54), as a
// property: for generated answers that hold no fact and no learning
// record, whatever run and whatever ref order came with them, the view is
// the view of not found. Seeded, so a failure replays.
describe('absent means absent, as a property', () => {
  function rng(seed: number) {
    let s = seed;
    return () => ((s = (s * 1103515245 + 12345) % 2 ** 31) / 2 ** 31);
  }

  it('every reduced answer reads exactly as not found', async () => {
    vi.spyOn(api, 'turnLearning').mockRejectedValue(new RequestFailed(404, null));
    const base = page();
    await screen.findByText(ABSENT);
    const notFound = text();
    base.unmount();
    vi.restoreAllMocks();
    const random = rng(76);
    for (let i = 0; i < 25; i++) {
      const run = random() < 0.3 ? undefined : { query_count: Math.floor(random() * 5), candidates: Array.from({ length: Math.floor(random() * 4) }, (_, j) => ({ target: `bookmark/${j + 10}`, score: random() })), paragraphs: [{ text: `secret ${i}` }] };
      answer({ facts: [], ...(run ? { retrieval_run: run } : {}) });
      const one = page();
      await waitFor(() => expect(text()).toContain(ABSENT));
      expect(text()).toBe(notFound);
      one.unmount();
      vi.restoreAllMocks();
    }
  });
});
