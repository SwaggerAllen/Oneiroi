import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { act, cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { useRef, type ReactNode } from 'react';
import { RequestFailed } from '../../../api/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { fail, installApi, type ApiMocks } from '../../../stories/mockApi';
import { draftKey, useDraft, useDrafts } from '../../state/drafts';
import { SubjectContext, type Subject } from '../../state/resident';
import { CitePlus, WithCite } from './CitePlus';
import { TextArea } from '../../settings/common';
import { ProposeFromReach } from './ProposePromotion';
import { loadRecent, remember } from './recent';
import type { CiteScope } from './scope';
import { buildCitation } from '../copy';
import { Markdown } from '../../chat/Markdown';

// The citation picker (client#46 to client#51), held to screen:next-shell's
// acceptance examples, each test named by its number.

const SRV = 'oneiroi.example';
const A = 'a'.repeat(40);
const B = 'b'.repeat(40);
const C2 = 'c'.repeat(40);
const LILY = { id: 'r1', slug: 'lily', name: 'Lily' };
const SCARLETT = { id: 'r2', slug: 'scarlett', name: 'Scarlett' };
const HOUSE: Subject = { id: 'house', slug: 'house', name: 'The house', kind: 'house' };
const HER: Subject = { ...LILY, kind: 'resident' };

// React Aria reads meta tags via CSS.escape, missing from jsdom.
globalThis.CSS ??= { escape: (s: string) => s } as unknown as typeof CSS;

let wide = true;
window.matchMedia = ((media: string) =>
  ({ matches: wide, media, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList) as typeof window.matchMedia;

const setter = vi.fn();

// A house read as the server answers it: a thread's content is the whole rendered thread, its opening post its trunk.
const houseDoc = (path: string, title: string, commit = A, extra: object = {}) => ({
  path,
  kind: path.startsWith('threads/') ? 'thread' : 'document',
  title,
  ...(path.startsWith('threads/')
    ? {
        content: `# ${title}\n${path}, posted by Lily's witness at 2026-10-26T12:00:00Z\n\nThe words of ${title}.\n`,
        trunk: { body: `The words of ${title}.\n`, meta: { by: "Lily's witness", by_kind: 'witness', posted_at: '2026-10-26T12:00:00Z', title }, path: `${path}/trunk.md`, use_citations: [] },
        thread_kind: 'house',
        reacts: [],
      }
    : { content: `The words of ${title}.` }),
  commit,
  cited_as: `house/strut:${path.startsWith('threads/') ? `thread/${path.slice(8)}` : `doc/${path}`}@${commit.slice(0, 12)}`,
  ...extra,
});

const reply = (n: number, by = 'Scarlett', body = `Reply ${n} words.`) => ({
  path: `threads/plans/replies/${String(n).padStart(4, '0')}-x.md`,
  meta: { at: '2026-10-26T12:00:00Z', by, by_id: 'p1', by_kind: 'resident', reply: String(n) },
  body: `${body}\n`,
  by_kind: 'resident',
  use_citations: [],
});

// A resolved follow always answers its whole `opens`; an unresolved one echoes the citation asked.
const followOk = (citation: string, extra: object = {}) => ({ citation, content: 'Followed words.', label: null, notices: [], opens: opensOf(), reason: null, resolved: true, words: null, ...extra });
const followNo = (reason: string, words: string, citation = '') => ({ citation, content: null, label: null, notices: [], opens: null, reason, resolved: false, words });

// The follow's answers as the server gives them (test/oneiroi_web/citation_picker_follow_routes_test.exs pins each shape).
const opensOf = (over: object = {}) => ({ act: null, commit: null, key: null, kind: 'document', number: null, path: null, question: null, ref: null, reply: null, respell: null, scope: null, section: null, session: null, turn: null, ...over });
const queueOpens = (kind: 'task' | 'step' | 'question', number: number, over: object = {}) => opensOf({ kind, number, scope: 'house/strut', ...over });
/** Her document's follow: pinned, the commit it opens and its words. An unpinned read also names the commit it opened. */
const herDocFollow = (c: string, pinned?: boolean, commit = A, path = 'design/rivers.md', label = 'On rivers', content = 'The river runs.') =>
  pinned ? followOk(c, { label, content, opens: opensOf({ commit, path, scope: 'lily' }) }) : followOk(c, { label, content: null, opens: opensOf({ commit, path, scope: 'lily' }) });
/** A letter's follow: its label, then content as LetterTargets renders it, its head line and then its words. */
const letterFollow = (n: number, words: string, at = '2026-12-01 10:00 UTC') => ({
  label: `letter #${n} (lily) from Lily, to Andrew, ${at}`,
  content: `#${n} from Lily, to Andrew, ${at}:\n${words}`,
  opens: opensOf({ kind: 'letter', number: n, scope: 'lily' }),
});
/** A document's versions as the server answers them: versions are content hashes, and the current one carries its commit. */
/** Her search as the server answers it: a letter only from the letters scope, everything else from the scope asked. */
const bySearchScope = (answer: { q: string; scope: string; results: ({ type: string } & Record<string, unknown>)[] }) =>
  ((_id: string, q: string, scope: string) => ({ ...answer, q, scope, results: answer.results.filter((r) => (scope === 'letters') === (r.type === 'letter')) })) as never;
const docVersions = (path: string, commit: string | null) => ({
  path,
  current: '9'.repeat(64),
  published: null,
  versions: [{ act: 'written', actor: { id: 'r1', kind: 'resident' }, at: '2026-10-26T12:00:00Z', bytes: 26, commit, committed_at: commit ? '2026-10-26T12:00:01Z' : null, current: true, note: null, restorable: true, version: '9'.repeat(64) }],
});

// A house hit as search answers it: a thread's carries its citation pinned at the search index's revision, never the read's commit.
const hit = (type: 'thread' | 'document' | 'charter', path: string, title: string, citation?: string) => ({
  type,
  kind: type,
  path,
  title,
  at: null,
  snippet: `about ${title}`,
  ...(citation ? { citation } : type === 'thread' ? { citation: `house/strut:thread/${path.slice(8)}@${'e'.repeat(12)}`, revision: 'e'.repeat(40) } : {}),
});

function base(over: ApiMocks = {}): ApiMocks {
  return {
    me: { account_id: 'a1', email: 'w@x', residents: ['r1', 'r2'], server: SRV },
    residents: [LILY, SCARLETT] as never,
    householdShelf: { slug: 'strut', contract: '', total: 0, from: 0, next: null, threads: [], documents: [] } as never,
    householdSearch: { q: '', scope: 'everything', results: [] },
    search: bySearchScope({ q: '', scope: 'everything', results: [] }),
    queue: { tasks: [{ number: 195, title: 'The picker', status: 'open' }, { number: 55, title: 'Old work', status: 'open' }] } as never,
    ...over,
  } as ApiMocks;
}

function Harness({ name = 'box', initial }: { name?: string; initial?: string }) {
  const [value, setValue] = useDraft(draftKey('test', name), initial ?? '');
  const ref = useRef<HTMLTextAreaElement>(null);
  const set = (t: string) => {
    setter(name, t);
    setValue(t);
  };
  return (
    <div>
      <textarea ref={ref} aria-label={name} value={value} onChange={(e) => setValue(e.target.value)} />
      <CitePlus target={ref} value={value} onChange={set} />
    </div>
  );
}

function Frame({ subject, children, scope }: { subject: Subject; children: ReactNode; scope?: CiteScope }) {
  void scope;
  return (
    <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
      <SubjectContext.Provider value={subject}>{children}</SubjectContext.Provider>
    </QueryClientProvider>
  );
}

function mount(mocks: ApiMocks, subject: Subject = HOUSE, boxes: ReactNode = <Harness />) {
  installApi(mocks);
  return render(<Frame subject={subject}>{boxes}</Frame>);
}

const box = (name = 'box') => screen.getByLabelText(name) as HTMLTextAreaElement;
const openPicker = (i = 0) => {
  const plus = screen.getAllByRole('button', { name: 'Add a citation' })[i];
  fireEvent.pointerDown(plus);
  fireEvent.click(plus);
  return screen.getByRole('dialog', { name: 'Add a citation' });
};
const search = () => screen.getByRole('combobox', { name: 'Search for a citation' });
const typeIn = (q: string) => fireEvent.change(search(), { target: { value: q } });
const option = (name: RegExp | string) => screen.findByRole('option', { name });
const preview = () => screen.findByTestId('citation-preview');
const insertButton = () => screen.getByRole('button', { name: 'Insert' });
/** A row's title: what its option is named by, apart from its facts (kind, workspace, date). */
const titleOf = (o: HTMLElement) => document.getElementById(o.getAttribute('aria-labelledby') ?? '')?.textContent ?? null;
/** A row's facts line (O4), by its title. */
const factsOf = async (name: RegExp | string) => within(await option(name)).getByTestId('row-facts').textContent;

beforeEach(() => {
  wide = true;
  setter.mockClear();
  localStorage.clear();
});
afterEach(() => cleanup());

describe('screen:next-shell, the citation picker', () => {
  it('example 1: Recent, re-read from a fresh house read, previews the full pin and inserts exactly that', async () => {
    remember('a1', SRV, { citation: `house/strut@${SRV}:doc/plans/week.md`, title: 'An old title', scope: 'house' });
    let reads = 0;
    mount(base({ householdRead: (path: string) => (reads++, houseDoc(path, 'The week')) as never }));
    openPicker();
    expect(await screen.findByText('Checking your recent citations…')).toBeTruthy();
    fireEvent.click(await option(/The week/));
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:doc/plans/week.md@${A}`);
    expect(screen.queryByText('An old title')).toBeNull();
    fireEvent.click(insertButton());
    expect(setter).toHaveBeenCalledTimes(1);
    expect(setter).toHaveBeenCalledWith('box', `house/strut@${SRV}:doc/plans/week.md@${A}`);
    expect(reads).toBe(1);
  });

  it("example 2: her document, its current commit, the pinned follow there and that answer's excerpt", async () => {
    const follow = vi.fn((_id: string, c: string, pinned?: boolean) => herDocFollow(c, pinned));
    mount(
      base({
        search: bySearchScope({ q: 'rivers', scope: 'everything', results: [{ type: 'document', ref: { path: 'design/rivers.md' }, title: 'rivers', snippet: 'a hit', at: null, score: null }] }),
        versions: docVersions('design/rivers.md', A) as never,
        citationFollow: follow as never,
      }),
      HER,
    );
    openPicker();
    typeIn('rivers');
    fireEvent.click(await option(/rivers/));
    expect((await preview()).textContent).toBe(`lily@${SRV}:design/rivers.md@${A}`);
    expect(buildCitation({ scope: LILY.slug, kind: 'design', target: 'rivers.md', pin: A }, SRV)).toEqual({ ok: (await preview()).textContent });
    expect(screen.queryByRole('button', { name: /^Copy citation/ })).toBeNull();
    expect(follow).toHaveBeenCalledWith('r1', `lily:design/rivers.md@${A}`, true);
    fireEvent.click(screen.getByRole('button', { name: 'Show the excerpt' }));
    expect(screen.getByText('The river runs.')).toBeTruthy();
    fireEvent.click(insertButton());
    expect(setter).toHaveBeenCalledWith('box', `lily@${SRV}:design/rivers.md@${A}`);
  });

  it("uses the key from the outside copy the pinned follow opened", async () => {
    const path = 'external/doc/github/org/project/source.ts.md';
    const content = '---\nkind: doc\nkey: github/org/project/source.ts\ncommit: 39597c9\n---\nThe source.';
    mount(
      base({
        search: bySearchScope({ q: 'source', scope: 'everything', results: [{ type: 'document', ref: { path }, title: 'source', snippet: 'a hit', at: null, score: null }] }),
        versions: docVersions(path, A) as never,
        citationFollow: ((_id: string, c: string, pinned?: boolean) => herDocFollow(c, pinned, A, path, 'source', content)) as never,
      }),
      HER,
    );
    openPicker();
    typeIn('source');
    fireEvent.click(await option(/source/));
    expect((await preview()).textContent).toBe(`lily@${SRV}:doc/github/org/project/source.ts@${A}`);
  });

  it('example 3: uncommitted, Insert disabled', async () => {
    mount(
      base({
        search: bySearchScope({ q: 'rivers', scope: 'everything', results: [{ type: 'document', ref: { path: 'design/rivers.md' }, title: 'rivers', snippet: '', at: null, score: null }] }),
        versions: docVersions('design/rivers.md', null) as never,
      }),
      HER,
    );
    openPicker();
    typeIn('rivers');
    fireEvent.click(await option(/rivers/));
    expect(await screen.findByText("This document's latest write isn't committed yet")).toBeTruthy();
    expect((insertButton() as HTMLButtonElement).disabled).toBe(true);
  });

  it('example 4: a thread grows; the replies read lists 1 to 5 at A, and a reply landing while open is not listed', async () => {
    let replies = [1, 2, 3, 4, 5].map((n) => reply(n));
    let commit = A;
    const read = vi.fn((path: string) => houseDoc(path, 'Plans', commit, { replies }));
    mount(base({ householdSearch: { q: 'plans', scope: 'everything', results: [hit('thread', 'threads/plans', 'Plans')] }, householdRead: read as never }));
    openPicker();
    typeIn('plans');
    await option(/Plans/);
    fireEvent.keyDown(search(), { key: 'ArrowRight' });
    expect(await screen.findAllByRole('option')).toHaveLength(5);
    replies = [...replies, reply(6)];
    commit = B;
    fireEvent.keyDown(search(), { key: 'ArrowDown' });
    fireEvent.keyDown(search(), { key: 'ArrowDown' });
    fireEvent.keyDown(search(), { key: 'ArrowDown' });
    fireEvent.keyDown(search(), { key: 'Enter' });
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:thread/plans/4@${A}`);
    expect(screen.getByRole('region', { name: 'Preview' }).textContent).toContain('Plans · #4 · Scarlett · Reply 4 words.');
    expect(screen.getAllByRole('option')).toHaveLength(5);
    expect(read).toHaveBeenCalledTimes(1);
    // Left goes back, one level only.
    fireEvent.keyDown(search(), { key: 'ArrowLeft' });
    await waitFor(() => expect(screen.getAllByRole('option')).toHaveLength(1));
    expect(screen.getByRole('option').textContent).toContain('Replies ›');
  });

  it('example 5: a letter, followed and resolved, has no pin', async () => {
    mount(
      base({
        // Her letters come only from the letters scope; everything answers documents, bookmarks and transcript turns.
        search: ((_id: string, q: string, scope: string) => ({ q, scope, results: scope === 'letters' ? [{ type: 'letter', ref: { number: 3 }, title: '#3 · Lily → Andrew', snippet: 'Dear you', at: '2026-12-01T10:00:00Z', score: null }] : [] })) as never,
        citationFollow: ((_id: string, c: string) => followOk(c, letterFollow(3, 'Dear you,\nthe river.'))) as never,
      }),
      HER,
    );
    openPicker();
    typeIn('dear');
    fireEvent.click(await option(/#3 · Lily → Andrew/));
    expect((await preview()).textContent).toBe(`lily@${SRV}:letter/3`);
  });

  it("example 6: a step by number, no notices, its row its number, verb and task's title", async () => {
    mount(base({ citationFollow: ((_id: string, c: string) => followOk(c, { label: 'step 195.1 build of task #195 (house/strut), ready', opens: queueOpens('step', 195, { act: '195.1' }), content: 'Step 195.1 build of task #195 The picker\nHolder: Lily · ready' })) as never }));
    openPicker();
    typeIn('195.1');
    const row = await option(/195\.1 build · The picker/);
    fireEvent.click(row);
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:step/195.1`);
    expect(screen.queryAllByRole('note')).toHaveLength(0);
    fireEvent.click(insertButton());
    expect(setter).toHaveBeenCalledWith('box', `house/strut@${SRV}:step/195.1`);
  });

  it('example 7: unknown numbers, nothing insertable', async () => {
    mount(base({ citationFollow: ((_id: string, c: string) => (c.includes('task/') ? followNo('no_such_task', 'no such task', c) : followNo('no_such_step', 'no such step', c))) as never }));
    openPicker();
    typeIn('#9999');
    fireEvent.click(await option(/task 9999/));
    expect((await screen.findAllByText('no such task')).length).toBeGreaterThan(0);
    expect((insertButton() as HTMLButtonElement).disabled).toBe(true);
    typeIn('195.42');
    fireEvent.click(await option(/step 195\.42/));
    expect((await screen.findAllByText('no such step')).length).toBeGreaterThan(0);
    expect((insertButton() as HTMLButtonElement).disabled).toBe(true);
  });

  it('example 8: a question a person withdrew shows "withdrawn" above the string, and inserts', async () => {
    mount(
      base({
        citationFollow: ((_id: string, c: string) => followOk(c, { label: 'question 50.8/q1 of task #50 (house/strut), withdrawn', opens: queueOpens('question', 50, { question: '50.8/q1' }), content: 'Question 50.8/q1 on step 50.8 of task #50 Fifty\nAsked by Lily · to Andrew · withdrawn\nDecision: Which way\nLean: left' })) as never,
        queueQuestion: { question: { status: 'withdrawn', decision: 'Which way', title: 'Fifty' } } as never,
      }),
    );
    openPicker();
    typeIn('50.8/q1');
    fireEvent.click(await option(/50\.8\/q1/));
    expect((await screen.findByRole('note')).textContent).toBe('withdrawn');
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:question/50.8/q1`);
    expect((insertButton() as HTMLButtonElement).disabled).toBe(false);
  });

  it("example 9: a scene is listed dimmed and can't be inserted", async () => {
    mount(base({ search: bySearchScope({ q: 'walk', scope: 'everything', results: [{ type: 'scene', ref: { day: '2026-12-01', id: null, path: 'scenes/x.md' }, title: 'The walk', snippet: '', at: null, score: null }] }) }), HER);
    openPicker();
    typeIn('walk');
    const row = await option(/The walk/);
    expect(row.getAttribute('aria-disabled')).toBe('true');
    fireEvent.click(row);
    await waitFor(() => expect(screen.getAllByText("Scenes can't be cited yet").length).toBe(2));
    expect((insertButton() as HTMLButtonElement).disabled).toBe(true);
  });

  it("example 10: the charter's string is the read's own citation, pinned at the full commit", async () => {
    mount(base({ householdSearch: { q: 'charter', scope: 'everything', results: [hit('charter', 'CONTRACT.md', 'The household contract')] }, householdRead: ((p: string) => houseDoc(p, 'The household contract')) as never }));
    openPicker();
    typeIn('charter');
    fireEvent.click(await option(/household contract/));
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:doc/CONTRACT.md@${A}`);
  });

  it('example 11: revoked, her Recent entries are followed, refused and deleted, nothing of them shown', async () => {
    for (const c of ['letter/1', 'letter/2', 'design/x.md']) remember('a1', SRV, { citation: `lily@${SRV}:${c}`, title: `Kept ${c}`, scope: 'resident:lily' });
    mount(base({ citationFollow: fail(403, 'witnesses_read is off'), versions: fail(403, 'witnesses_read is off') }), HER);
    openPicker();
    expect(await screen.findByText('3 recent citations are no longer available')).toBeTruthy();
    expect(screen.queryByText(/Kept/)).toBeNull();
    expect(loadRecent('a1', SRV)).toEqual([]);
  });

  it('example 12 (a): an unnamed house', async () => {
    mount(base({ householdSearch: { q: 'week', scope: 'everything', results: [hit('document', 'plans/week.md', 'The week')] }, householdRead: ((p: string) => ({ ...houseDoc(p, 'The week'), cited_as: null })) as never }));
    openPicker();
    typeIn('week');
    fireEvent.click(await option(/The week/));
    expect(await screen.findByText('This house has no name for citations yet')).toBeTruthy();
    expect((insertButton() as HTMLButtonElement).disabled).toBe(true);
  });

  it("example 12 (b): a commit not 7 to 40 hex, or a citation not matching the hit, can't be confirmed", async () => {
    let doc = (p: string) => ({ ...houseDoc(p, 'The week'), commit: 'xyz' });
    mount(base({ householdSearch: { q: 'week', scope: 'everything', results: [hit('document', 'plans/week.md', 'The week', 'house/strut:doc/plans/other.md')] }, householdRead: ((p: string) => doc(p)) as never }));
    openPicker();
    typeIn('week');
    fireEvent.click(await option(/The week/));
    expect(await screen.findByText("This result's version couldn't be confirmed")).toBeTruthy();
    doc = (p: string) => houseDoc(p, 'The week');
    fireEvent.click(await option(/The week/));
    await waitFor(() => expect(screen.getByText("This result's version couldn't be confirmed")).toBeTruthy());
    expect((insertButton() as HTMLButtonElement).disabled).toBe(true);
  });

  it('example 12 (c): a Recent entry edited to something unparseable is deleted unseen', async () => {
    localStorage.setItem(`oneiroi.citations.recent|a1|${SRV}`, JSON.stringify([{ citation: 'not a citation at all', title: 'Edited', scope: 'house', at: 'x' }]));
    mount(base());
    openPicker();
    expect(await screen.findByText('1 recent citation is no longer available')).toBeTruthy();
    expect(screen.queryByText('Edited')).toBeNull();
    expect(loadRecent('a1', SRV)).toEqual([]);
  });

  it("example 13: no server name, search and preview work and every Insert is disabled; Recent is off", async () => {
    mount(base({ me: { account_id: 'a1', email: 'w@x', residents: ['r1'], server: null }, householdSearch: { q: 'week', scope: 'everything', results: [hit('document', 'plans/week.md', 'The week')] }, householdRead: ((p: string) => houseDoc(p, 'The week')) as never }));
    openPicker();
    expect(await screen.findByText("Recent is off: this server's name isn't set")).toBeTruthy();
    typeIn('week');
    fireEvent.click(await option(/The week/));
    expect(await screen.findByText("Can't form the full citation: this server's name isn't set")).toBeTruthy();
    expect(within(screen.getByRole('region', { name: 'Preview' })).getByText('The week')).toBeTruthy();
    expect((insertButton() as HTMLButtonElement).disabled).toBe(true);
  });

  it('example 14: Enter selects and never inserts; a second Enter does nothing more; Ctrl/Cmd-Enter inserts', async () => {
    mount(base({ householdSearch: { q: 'week', scope: 'everything', results: [hit('document', 'plans/week.md', 'The week')] }, householdRead: ((p: string) => houseDoc(p, 'The week')) as never }));
    openPicker();
    typeIn('week');
    await option(/The week/);
    fireEvent.keyDown(search(), { key: 'Enter' });
    expect((await preview()).textContent).toContain('plans/week.md');
    fireEvent.keyDown(search(), { key: 'Enter' });
    expect(setter).not.toHaveBeenCalled();
    expect(screen.getByRole('dialog')).toBeTruthy();
    fireEvent.keyDown(search(), { key: 'Enter', ctrlKey: true });
    expect(setter).toHaveBeenCalledTimes(1);
  });

  it('example 15: Cancel restores the selection after a draft sync added text at the end', async () => {
    mount(base(), HOUSE, <Harness initial="see the words here" />);
    const el = box();
    el.focus();
    el.setSelectionRange(4, 9);
    openPicker();
    act(() => useDrafts.getState().put(draftKey('test', 'box'), 'see the words here, synced'));
    fireEvent.keyDown(search(), { key: 'Escape' });
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
    await waitFor(() => expect(document.activeElement).toBe(el));
    expect(el.value).toBe('see the words here, synced');
    expect([el.selectionStart, el.selectionEnd]).toEqual([4, 9]);
    expect(setter).not.toHaveBeenCalled();
  });

  it('example 16: overlap disables Insert with its words; Cancel puts the caret at the end of the changed span', async () => {
    mount(base({ householdSearch: { q: 'week', scope: 'everything', results: [hit('document', 'plans/week.md', 'The week')] }, householdRead: ((p: string) => houseDoc(p, 'The week')) as never }), HOUSE, <Harness initial="see the words here" />);
    const el = box();
    el.setSelectionRange(4, 9);
    openPicker();
    act(() => useDrafts.getState().put(draftKey('test', 'box'), 'see THE NEW words here'));
    typeIn('week');
    fireEvent.click(await option(/The week/));
    await preview();
    expect(screen.getByText('Your text changed where the cursor was — cancel and place it again')).toBeTruthy();
    expect((insertButton() as HTMLButtonElement).disabled).toBe(true);
    fireEvent.click(screen.getByRole('button', { name: 'Cancel' }));
    await waitFor(() => expect(document.activeElement).toBe(el));
    expect([el.selectionStart, el.selectionEnd]).toEqual([11, 11]);
    expect(setter).not.toHaveBeenCalled();
  });

  it('example 17: composing, Enter in the search field selects nothing; the shortcut in the input does nothing mid-composition', async () => {
    mount(base({ householdSearch: { q: 'week', scope: 'everything', results: [hit('document', 'plans/week.md', 'The week')] }, householdRead: ((p: string) => houseDoc(p, 'The week')) as never }));
    const el = box();
    fireEvent.compositionStart(el);
    fireEvent.keyDown(el, { key: 'K', ctrlKey: true, shiftKey: true });
    expect(screen.queryByRole('dialog')).toBeNull();
    fireEvent.compositionEnd(el);
    fireEvent.keyDown(el, { key: 'K', ctrlKey: true, shiftKey: true });
    expect(screen.getByRole('dialog')).toBeTruthy();
    typeIn('week');
    await option(/The week/);
    fireEvent.keyDown(search(), { key: 'Enter', isComposing: true });
    expect(screen.queryByRole('region', { name: 'Preview' })).toBeNull();
  });

  it('example 18: on a phone, a bottom sheet; after Insert the caret returns after the citation; after ( no space', async () => {
    wide = false;
    mount(base({ householdSearch: { q: 'week', scope: 'everything', results: [hit('document', 'plans/week.md', 'The week')] }, householdRead: ((p: string) => houseDoc(p, 'The week')) as never }), HOUSE, <Harness initial="see" />);
    const el = box();
    el.setSelectionRange(3, 3);
    openPicker();
    typeIn('week');
    fireEvent.click(await option(/The week/));
    await preview();
    fireEvent.click(insertButton());
    const want = `see house/strut@${SRV}:doc/plans/week.md@${A}`;
    expect(setter).toHaveBeenCalledWith('box', want);
    await waitFor(() => expect(document.activeElement).toBe(el));
    expect(el.selectionStart).toBe(want.length);
    act(() => useDrafts.getState().put(draftKey('test', 'box'), '('));
    el.setSelectionRange(1, 1);
    openPicker();
    typeIn('week');
    fireEvent.click(await option(/The week/));
    await preview();
    fireEvent.click(insertButton());
    expect(setter).toHaveBeenLastCalledWith('box', `(house/strut@${SRV}:doc/plans/week.md@${A}`);
  });

  it('example 19: out of reach, never a result; in Recent, refused and deleted unseen', async () => {
    remember('a1', SRV, { citation: `house/strut@${SRV}:thread/hidden`, title: 'Hidden', scope: 'house' });
    mount(base({ householdRead: fail(404, 'No such thread.') }));
    openPicker();
    expect(await screen.findByText('1 recent citation is no longer available')).toBeTruthy();
    expect(screen.queryByText('Hidden')).toBeNull();
    typeIn('Hidden');
    expect(await screen.findByText('Nothing found.')).toBeTruthy();
  });

  it("example 20: a Recent reply read in its thread as it stands now, at B, with its thread's title, number, author and first line", async () => {
    remember('a1', SRV, { citation: `house/strut@${SRV}:thread/plans/4@${A}`, title: 'Old', scope: 'house' });
    mount(base({ householdRead: ((p: string) => houseDoc(p, 'Plans', B, { replies: [1, 2, 3, 4, 5, 6, 7, 8, 9].map((n) => reply(n, 'Lily', `Line ${n}\nmore`)) })) as never }));
    openPicker();
    fireEvent.click(await option('Plans · #4 · Lily · Line 4'));
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:thread/plans/4@${B}`);
  });

  it("example 21: a Recent reply that isn't there is deleted unseen and counted, its stored title not shown", async () => {
    remember('a1', SRV, { citation: `house/strut@${SRV}:thread/plans/70`, title: 'Seventy', scope: 'house' });
    mount(base({ householdRead: ((p: string) => houseDoc(p, 'Plans', B, { replies: [1, 2, 3, 4, 5, 6, 7, 8, 9].map((n) => reply(n)) })) as never }));
    openPicker();
    expect(await screen.findByText('1 recent citation is no longer available')).toBeTruthy();
    expect(screen.queryByText('Seventy')).toBeNull();
    expect(loadRecent('a1', SRV)).toEqual([]);
  });

  it('example 22: a server-qualified citation links where its short form does; naming another server it stays inert', async () => {
    installApi(base());
    render(
      <Frame subject={HER}>
        <Markdown text={`See house/strut@${SRV}:doc/plans/week.md and house/strut@other.example:doc/plans/week.md.`} onCite={() => undefined} />
      </Frame>,
    );
    const link = await screen.findByRole('link', { name: `house/strut@${SRV}:doc/plans/week.md` });
    expect(link.getAttribute('href')).toBe('#/house/records/doc/plans/week.md');
    expect(screen.queryByRole('link', { name: 'house/strut@other.example:doc/plans/week.md' })).toBeNull();
    expect(screen.getByText('house/strut@other.example:doc/plans/week.md')).toBeTruthy();
  });

  it('example 23: an archived task shows its notice above the string and inserts; a completed task inserts plainly', async () => {
    mount(
      base({
        citationFollow: ((_id: string, c: string) =>
          c.endsWith('/55')
            ? followOk(c, { label: 'task #55 Old work (house/strut), dropped', notices: [{ reason: 'task_archived', to: null, words: 'archived on 2026-12-01 by Andrew' }], opens: queueOpens('task', 55) })
            : followOk(c, { label: 'task #195 The picker (house/strut), complete', opens: queueOpens('task', 195) })) as never,
      }),
    );
    openPicker();
    typeIn('#55');
    fireEvent.click(await option(/#55 Old work/));
    expect((await screen.findByRole('note')).textContent).toBe('archived on 2026-12-01 by Andrew');
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:task/55`);
    expect((insertButton() as HTMLButtonElement).disabled).toBe(false);
    typeIn('T195');
    fireEvent.click(await option(/#195 The picker/));
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:task/195`);
    expect(screen.queryAllByRole('note')).toHaveLength(0);
  });

  it('example 24: a removed step follows with its removal notice, is not "no such step", and inserts', async () => {
    mount(base({ citationFollow: ((_id: string, c: string) => followOk(c, { label: 'step 55.3 of task #55 (house/strut), removed', notices: [{ reason: 'step_removed_by_reset', to: null, words: 'removed by the template reset on 2026-12-02 by Andrew, replaced' }], opens: queueOpens('step', 55, { act: '55.3' }), content: 'removed by the template reset on 2026-12-02 by Andrew, replaced' })) as never }));
    openPicker();
    typeIn('55.3');
    fireEvent.click(await option(/55\.3/));
    expect((await screen.findByRole('note')).textContent).toContain('removed by the template reset');
    expect(screen.queryByText('no such step')).toBeNull();
    fireEvent.click(insertButton());
    expect(setter).toHaveBeenCalledWith('box', `house/strut@${SRV}:step/55.3`);
  });

  it('example 25: an old question alias is respelled, said so, inserted and kept respelled', async () => {
    mount(
      base({
        citationFollow: ((_id: string, c: string) => followOk(c, { label: 'old question alias 50.15, question 50.8/q1 of task #50 (house/strut), open', opens: queueOpens('question', 50, { question: '50.8/q1', respell: '50.8/q1' }), content: 'Question 50.8/q1 on step 50.8 of task #50 Fifty\nAsked by Lily · to Andrew · open\nDecision: Which way\nLean: left' })) as never,
        queueQuestion: { question: { status: 'open', decision: 'Which way', title: 'Fifty' } } as never,
      }),
    );
    openPicker();
    typeIn('50.15');
    fireEvent.click(await option(/50\.8\/q1/));
    expect((await screen.findByRole('note')).textContent).toBe('50.15 is an old name for question 50.8/q1');
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:question/50.8/q1`);
    fireEvent.click(insertButton());
    expect(setter).toHaveBeenCalledWith('box', `house/strut@${SRV}:question/50.8/q1`);
    expect(loadRecent('a1', SRV)[0].citation).toBe(`house/strut@${SRV}:question/50.8/q1`);
  });

  it("example 27: two inputs on one screen, each \"+\" inserts into its own draft alone", async () => {
    mount(
      base({ householdSearch: { q: 'week', scope: 'everything', results: [hit('document', 'plans/week.md', 'The week')] }, householdRead: ((p: string) => houseDoc(p, 'The week')) as never }),
      HOUSE,
      <>
        <Harness name="review note" />
        <Harness name="thread reply" initial="kept" />
      </>,
    );
    openPicker(0);
    typeIn('week');
    fireEvent.click(await option(/The week/));
    await preview();
    fireEvent.click(insertButton());
    expect(setter).toHaveBeenCalledTimes(1);
    expect(setter).toHaveBeenCalledWith('review note', `house/strut@${SRV}:doc/plans/week.md@${A}`);
    expect(useDrafts.getState().drafts[draftKey('test', 'thread reply')]).toBeUndefined();
    expect(box('thread reply').value).toBe('kept');
  });

  it('example 28: opening and cancelling over an empty composer writes no draft; the caret is restored', async () => {
    mount(base());
    const el = box();
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'Cancel' }));
    await waitFor(() => expect(document.activeElement).toBe(el));
    expect(setter).not.toHaveBeenCalled();
    expect(useDrafts.getState().drafts).toEqual({});
  });

  it("example 29: the filter off, the house composer finds only the house's threads and documents", async () => {
    const herSearch = vi.fn(() => ({ q: 'week', scope: 'records', results: [{ type: 'document', ref: { path: 'design/week.md' }, title: 'Her week', snippet: '', at: null, score: null }] }));
    mount(base({ householdSearch: { q: 'week', scope: 'everything', results: [hit('document', 'plans/week.md', 'The week'), hit('thread', 'threads/week', 'On the week')] }, search: herSearch as never }));
    openPicker();
    typeIn('week');
    await option(/The week/);
    expect(screen.getAllByRole('option')).toHaveLength(2);
    expect(screen.queryByText('Her week')).toBeNull();
    expect(herSearch).not.toHaveBeenCalled();
    expect(screen.queryByText(/can't be shared here/)).toBeNull();
  });

  const reachMocks = (reachOf: (id: string) => unknown) =>
    base({
      householdSearch: { q: 'week', scope: 'everything', results: [hit('document', 'plans/week.md', 'The week')] },
      search: ((id: string) => ({
        q: 'week',
        scope: 'records',
        results:
          id === 'r1'
            ? [
                { type: 'document', ref: { path: 'design/week.md' }, title: 'Her week', snippet: '', at: null, score: null },
                { type: 'document', ref: { path: 'design/held.md' }, title: 'Held week', snippet: '', at: null, score: null },
                { type: 'bookmark', ref: { number: 4 }, title: 'Her bookmark', snippet: '', at: null, score: null },
              ]
            : [],
      })) as never,
      householdReach: ((id: string) => reachOf(id)) as never,
      versions: docVersions('design/week.md', C2) as never,
      citationFollow: ((_id: string, c: string, pinned?: boolean) => herDocFollow(c, pinned, C2, 'design/week.md', 'Her week', 'Her week words.')) as never,
      letterAddresses: ['The house conversation', 'andrew@example.com'],
      sendLetter: { number: 12 },
    });

  it('example 30: the filter on, her promotable document listed with the private words, the held one counted, her bookmark not listed', async () => {
    mount(reachMocks(() => ({ documents: [{ path: 'design/week.md', commit: C2, reach: 'promotable' }, { path: 'design/held.md', commit: null, reach: 'held' }] })));
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'This workspace' }));
    expect(screen.getByRole('button', { name: 'Anything we could share here' }).getAttribute('aria-pressed')).toBe('true');
    typeIn('week');
    const row = await option(/Her week/);
    expect(within(row).getByText('Private: only you and Lily can open this version until she promotes it')).toBeTruthy();
    expect(screen.queryByText('Held week')).toBeNull();
    expect(screen.getByText("1 document can't be shared here")).toBeTruthy();
    expect(screen.queryByText('Her bookmark')).toBeNull();
  });

  it('example 31: Propose promotion opens a letter naming the citation and commit; sent, it reads "Proposed"; he inserts', async () => {
    const send = vi.fn(() => ({ number: 12 }));
    mount({ ...reachMocks(() => ({ documents: [{ path: 'design/week.md', commit: C2, reach: 'promotable' }] })), sendLetter: send as never });
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'This workspace' }));
    typeIn('week');
    fireEvent.click(await option(/Her week/));
    const want = `lily@${SRV}:design/week.md@${C2}`;
    expect((await preview()).textContent).toBe(want);
    const region = screen.getByRole('region', { name: 'Preview' });
    expect(within(region).getByText('Private: only you and Lily can open this version until she promotes it')).toBeTruthy();
    fireEvent.click(within(region).getByRole('button', { name: 'Propose promotion' }));
    const letter = (await screen.findByLabelText('Your letter to Lily')) as HTMLTextAreaElement;
    // No "+" in the letter: it is prewritten around the one citation it proposes (client#47, 195.8/q1).
    expect(region.contains(letter)).toBe(true);
    expect(within(region).queryByRole('button', { name: 'Add a citation' })).toBeNull();
    expect(letter.value).toContain(want);
    expect(letter.value).toContain(C2);
    await waitFor(() => expect((screen.getByLabelText('Address') as HTMLSelectElement).value).toBe('The house conversation'));
    fireEvent.click(screen.getByRole('button', { name: 'Send the letter' }));
    expect(await screen.findByRole('button', { name: 'Proposed' })).toBeTruthy();
    expect(send).toHaveBeenCalledWith('r1', 'The house conversation', letter.value);
    expect(setter).not.toHaveBeenCalled();
    fireEvent.click(insertButton());
    expect(setter).toHaveBeenCalledWith('box', want);
  });

  it('example 32: once she promotes it reads "Shared with the house", with no button', async () => {
    mount(reachMocks(() => ({ documents: [{ path: 'design/week.md', commit: C2, reach: 'open' }] })));
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'This workspace' }));
    typeIn('week');
    fireEvent.click(await option(/Her week/));
    await preview();
    expect(within(screen.getByRole('region', { name: 'Preview' })).getByText('Shared with the house')).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Propose promotion' })).toBeNull();
  });

  it("example 33: titles in Recent, once re-read: a turn's conversation and start, a letter's first line, sender and date, a step's number, verb and task", async () => {
    remember('a1', SRV, { citation: `lily@${SRV}:transcript/s1/t4`, title: 'Morning talk · we spoke of rivers', scope: 'resident:lily' });
    remember('a1', SRV, { citation: `lily@${SRV}:letter/3`, title: 'stored letter', scope: 'resident:lily' });
    remember('a1', SRV, { citation: `house/strut@${SRV}:step/195.1`, title: 'stored step', scope: 'house' });
    mount(
      base({
        citationFollow: ((_id: string, c: string) =>
          c.includes('letter/')
            ? followOk(c, letterFollow(3, 'Dear Andrew,\nthe river.'))
            : c.includes('step/')
              ? followOk(c, { label: 'step 195.1 build of task #195 (house/strut), ready', opens: queueOpens('step', 195, { act: '195.1' }), content: 'Step 195.1 build of task #195 The picker\nHolder: Lily · ready' })
              : followOk(c, { label: 'session main s1, turn t4', content: null, opens: opensOf({ kind: 'transcript', scope: 'lily', session: 's1', turn: 't4' }) })) as never,
      }),
      HER,
    );
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'This workspace' }));
    expect(await option(/Morning talk · we spoke of rivers/)).toBeTruthy();
    expect(await option('Dear Andrew, · from Lily · 2026-12-01')).toBeTruthy();
    expect(await option('195.1 build · The picker')).toBeTruthy();
  });

  it("example 34: in Chat, filter off, her bookmarks, letters and documents; on, the house's threads and a housemate's promotable documents too, never her bookmarks or letters", async () => {
    mount(
      base({
        householdSearch: { q: 'river', scope: 'everything', results: [hit('thread', 'threads/river', 'River thread')] },
        // By scope, as the server answers: everything her documents and bookmarks, letters her letters, records her documents.
        search: ((id: string, q: string, scope: string) => {
          const who = id === 'r1' ? 'Lily' : 'Scarlett';
          const doc = { type: 'document', ref: { path: id === 'r1' ? 'design/river.md' : 'design/sea.md' }, title: `${who} doc`, snippet: '', at: '2026-10-26T12:00:00Z', score: 1 };
          const results =
            scope === 'letters'
              ? [{ type: 'letter', ref: { number: 2 }, title: `${who} letter`, snippet: '', at: '2026-10-26T12:00:00Z', score: null }]
              : scope === 'records'
                ? [doc]
                : [{ type: 'bookmark', ref: { number: 1 }, title: `${who} bookmark`, snippet: '', at: '2026-10-26T12:00:00Z', score: 1 }, doc];
          return { q, scope, read: 'exact', results };
        }) as never,
        householdReach: { documents: [{ path: 'design/sea.md', commit: C2, reach: 'promotable' }] },
      }),
      HER,
    );
    openPicker();
    typeIn('river');
    await option(/Lily doc/);
    expect(screen.getAllByRole('option').map(titleOf)).toEqual(['Lily bookmark', 'Lily doc', 'Lily letter']);
    fireEvent.click(screen.getByRole('button', { name: 'This workspace' }));
    await option(/Scarlett doc/);
    const names = screen.getAllByRole('option').map((o) => o.textContent ?? '');
    expect(names.some((n) => n.startsWith('River thread'))).toBe(true);
    expect(names.some((n) => n.includes('Scarlett bookmark') || n.includes('Scarlett letter'))).toBe(false);
  });

  it("example 35: the reach read's 404 for someone not her witness is no answer: nothing of her documents is shown", async () => {
    mount({ ...reachMocks(() => ({ documents: [] })), householdReach: fail(404, 'No such resident.') });
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'This workspace' }));
    typeIn('week');
    await option(/The week/);
    expect(screen.queryByText('Her week')).toBeNull();
    expect(screen.queryByText('Held week')).toBeNull();
    expect(screen.queryByText(/can't be shared here/)).toBeNull();
  });

  it('Recent: entries whose read failed for a network reason are not shown; the list says how many, with Retry', async () => {
    remember('a1', SRV, { citation: `house/strut@${SRV}:doc/plans/week.md`, title: 'Week', scope: 'house' });
    let down = true;
    mount(base({ householdRead: ((p: string) => (down ? Promise.reject(new TypeError('network')) : houseDoc(p, 'The week'))) as never }));
    openPicker();
    expect(await screen.findByText(/1 recent citation couldn't be checked/)).toBeTruthy();
    expect(screen.queryByText('Week')).toBeNull();
    expect(loadRecent('a1', SRV)).toHaveLength(1);
    down = false;
    fireEvent.click(screen.getByRole('button', { name: 'Retry' }));
    expect(await option(/The week/)).toBeTruthy();
  });

  it("a succession's input searches the house, shows no filter, and says not everyone may open it", async () => {
    installApi(base({ householdSearch: { q: 'week', scope: 'everything', results: [hit('document', 'plans/week.md', 'The week')] } }));
    function Box() {
      const ref = useRef<HTMLTextAreaElement>(null);
      return (
        <>
          <textarea ref={ref} aria-label="box" defaultValue="" />
          <CitePlus target={ref} value="" onChange={setter} scope={{ kind: 'succession' }} />
        </>
      );
    }
    render(
      <Frame subject={HER}>
        <Box />
      </Frame>,
    );
    openPicker();
    expect(screen.getByText('Not everyone here may be able to open this')).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'This workspace' })).toBeNull();
    typeIn('week');
    expect(await option(/The week/)).toBeTruthy();
  });
});

describe('Propose promotion where her citation opens (client#51)', () => {
  it('shows to her witness while the document reads promotable, naming the cited commit', async () => {
    installApi(base({ householdReach: { documents: [{ path: 'design/week.md', commit: C2, reach: 'promotable' }] }, letterAddresses: ['andrew@example.com'] }));
    render(
      <Frame subject={HER}>
        <ProposeFromReach owner={LILY} path="design/week.md" pin={A} />
      </Frame>,
    );
    fireEvent.click(await screen.findByRole('button', { name: 'Propose promotion' }));
    const letter = (await screen.findByLabelText('Your letter to Lily')) as HTMLTextAreaElement;
    expect(letter.value).toContain(`lily@${SRV}:design/week.md@${A}`);
    // Where her citation opens too, the letter has no "+" (client#47, 195.8/q1).
    expect(screen.queryByRole('button', { name: 'Add a citation' })).toBeNull();
  });

  it('shows nothing when the reach read refuses (not her witness) or the document is held', async () => {
    installApi(base({ householdReach: fail(404, 'No such resident.') }));
    const { unmount } = render(
      <Frame subject={HER}>
        <ProposeFromReach owner={LILY} path="design/week.md" />
      </Frame>,
    );
    await new Promise((r) => setTimeout(r, 20));
    expect(screen.queryByRole('button', { name: 'Propose promotion' })).toBeNull();
    unmount();
    installApi(base({ householdReach: { documents: [{ path: 'design/week.md', commit: null, reach: 'held' }] } }));
    render(
      <Frame subject={HER}>
        <ProposeFromReach owner={LILY} path="design/week.md" />
      </Frame>,
    );
    await new Promise((r) => setTimeout(r, 20));
    expect(screen.queryByRole('button', { name: 'Propose promotion' })).toBeNull();
  });
});

describe('round 2 (195.10): what the server answers, and failures said', () => {
  const reject = (status: number) => Promise.reject(new RequestFailed(status, { kind: 'test', meaning: `refused ${status}`, request_id: 't' }));
  const previewShown = () => document.querySelector('section[aria-label="Preview"]');
  const deferred = <T,>() => {
    let resolve!: (v: T) => void;
    const promise = new Promise<T>((r) => (resolve = r));
    return { promise, resolve };
  };

  it("a resident's document is followed pinned at its commit: only then does the follow open that commit (item 1)", async () => {
    const follow = vi.fn((_id: string, c: string, pinned?: boolean) => herDocFollow(c, pinned));
    mount(
      base({
        search: bySearchScope({ q: 'rivers', scope: 'everything', results: [{ type: 'document', ref: { path: 'design/rivers.md' }, title: 'rivers', snippet: 'a hit', at: null, score: null }] }),
        versions: docVersions('design/rivers.md', A) as never,
        citationFollow: follow as never,
      }),
      HER,
    );
    openPicker();
    typeIn('rivers');
    fireEvent.click(await option(/rivers/));
    expect((await preview()).textContent).toBe(`lily@${SRV}:design/rivers.md@${A}`);
    expect(follow).toHaveBeenCalledWith('r1', `lily:design/rivers.md@${A}`, true);
    expect((insertButton() as HTMLButtonElement).disabled).toBe(false);
  });

  it('a failed search says so in whyFailed\'s words, never "Nothing found." (5xx and network)', async () => {
    let answer: () => unknown = () => reject(502);
    mount(base({ householdSearch: (() => answer()) as never }));
    openPicker();
    typeIn('week');
    expect(await screen.findByText(/The search could not be read: the server answered with an error \(502\)\./)).toBeTruthy();
    expect(screen.queryByText('Nothing found.')).toBeNull();
    answer = () => Promise.reject(new TypeError('Failed to fetch'));
    fireEvent.click(within(screen.getByRole('alert')).getByRole('button', { name: 'Retry' }));
    expect(await screen.findByText(/The search could not be read: the server could not be reached\./)).toBeTruthy();
    answer = () => ({ q: 'week', scope: 'everything', results: [hit('document', 'plans/week.md', 'The week')] });
    fireEvent.click(within(screen.getByRole('alert')).getByRole('button', { name: 'Retry' }));
    expect(await option(/The week/)).toBeTruthy();
  });

  it('replies that fail to load say so, never "Nothing found."', async () => {
    mount(base({ householdSearch: { q: 'plans', scope: 'everything', results: [hit('thread', 'threads/plans', 'Plans')] }, householdRead: (() => reject(503)) as never }));
    openPicker();
    typeIn('plans');
    await option(/Plans/);
    fireEvent.keyDown(search(), { key: 'ArrowRight' });
    expect(await screen.findByText(/The replies could not be read: the server answered with an error \(503\)\./)).toBeTruthy();
    expect(screen.queryByText('Nothing found.')).toBeNull();
  });

  it("the Tasks chip's failed queue read says so, with Retry", async () => {
    let down = true;
    mount(base({ queue: (() => (down ? reject(500) : { tasks: [{ number: 195, title: 'The picker' }] })) as never }));
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'Tasks' }));
    expect(await screen.findByText(/The queue could not be read: the server answered with an error \(500\)\./)).toBeTruthy();
    down = false;
    fireEvent.click(within(screen.getByRole('alert')).getByRole('button', { name: 'Retry' }));
    expect(await option('#195 The picker')).toBeTruthy();
  });

  it("filter on, a housemate's failed search or reach read is said; only the reach read's 404 is silent", async () => {
    let failing: 'search' | 'reach' = 'search';
    mount(
      base({
        search: ((id: string) =>
          id === 'r2' && failing === 'search'
            ? reject(500)
            : { q: 'week', scope: 'records', results: id === 'r2' ? [{ type: 'document', ref: { path: 'design/week.md' }, title: 'Her week', snippet: '', at: null, score: null }] : [] }) as never,
        householdReach: (() => reject(502)) as never,
      }),
      HER,
    );
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'This workspace' }));
    typeIn('week');
    expect(await screen.findByText(/Scarlett's documents could not be read: the server answered with an error \(500\)\./)).toBeTruthy();
    failing = 'reach';
    fireEvent.click(within(screen.getByRole('alert')).getByRole('button', { name: 'Retry' }));
    expect(await screen.findByText(/Scarlett's documents could not be read: the server answered with an error \(502\)\./)).toBeTruthy();
    expect(screen.queryByText('Her week')).toBeNull();
  });

  it('Recent, filter on: a failed reach read counts the entry unchecked, with Retry, and keeps it', async () => {
    remember('a1', SRV, { citation: `scarlett@${SRV}:design/x.md`, title: 'Her x', scope: 'resident:scarlett' });
    mount(base({ householdReach: (() => reject(500)) as never }), HER);
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'This workspace' }));
    expect(await screen.findByText(/1 recent citation couldn't be checked/)).toBeTruthy();
    expect(screen.queryByText('Her x')).toBeNull();
    expect(loadRecent('a1', SRV)).toHaveLength(1);
  });

  it("Recent: with the residents read failed, her entries are unchecked and kept, never deleted (item 4)", async () => {
    remember('a1', SRV, { citation: `lily@${SRV}:letter/1`, title: 'Kept letter', scope: 'resident:lily' });
    remember('a1', SRV, { citation: `lily@${SRV}:design/x.md`, title: 'Kept doc', scope: 'resident:lily' });
    mount(base({ residents: (() => reject(500)) as never }), HER);
    openPicker();
    expect(await screen.findByText(/2 recent citations couldn't be checked/)).toBeTruthy();
    expect(screen.getByText(/Your residents could not be read: the server answered with an error \(500\)\./)).toBeTruthy();
    expect(screen.queryByText(/no longer available/)).toBeNull();
    expect(loadRecent('a1', SRV)).toHaveLength(2);
  });

  for (const status of [401, 408, 429, 500]) {
    it(`Recent: a follow answered ${status} is unchecked and kept (item 4)`, async () => {
      remember('a1', SRV, { citation: `lily@${SRV}:letter/1`, title: 'Kept letter', scope: 'resident:lily' });
      mount(base({ citationFollow: (() => reject(status)) as never }), HER);
      openPicker();
      expect(await screen.findByText(/1 recent citation couldn't be checked/)).toBeTruthy();
      expect(screen.queryByText(/no longer available/)).toBeNull();
      expect(loadRecent('a1', SRV)).toHaveLength(1);
    });
  }

  for (const status of [403, 404, 410]) {
    it(`Recent: a follow answered ${status} is gone, deleted and counted (item 4)`, async () => {
      remember('a1', SRV, { citation: `lily@${SRV}:letter/1`, title: 'Kept letter', scope: 'resident:lily' });
      mount(base({ citationFollow: (() => reject(status)) as never }), HER);
      openPicker();
      expect(await screen.findByText('1 recent citation is no longer available')).toBeTruthy();
      expect(loadRecent('a1', SRV)).toEqual([]);
    });
  }

  it("the house's failed read is said, and a queue number says why it can't be named, not that the house has no name", async () => {
    mount(base({ householdShelf: (() => reject(500)) as never, citationFollow: ((_id: string, c: string) => followOk(c)) as never }));
    openPicker();
    expect(await screen.findByText(/The house could not be read: the server answered with an error \(500\)\./)).toBeTruthy();
    typeIn('195.1');
    fireEvent.click(await option(/195\.1/));
    expect((await screen.findAllByText("Couldn't read the house: the server answered with an error (500)")).length).toBeGreaterThan(0);
    expect(screen.queryByText('This house has no name for citations yet')).toBeNull();
  });

  it('changing the filter drops a read in flight: its late answer brings no selection back (item 7)', async () => {
    const late = deferred<unknown>();
    mount(base({ householdSearch: { q: 'week', scope: 'everything', results: [hit('document', 'plans/week.md', 'The week')] }, householdRead: (() => late.promise) as never }), HER);
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'This workspace' }));
    typeIn('week');
    fireEvent.click(await option(/The week/));
    expect(previewShown()).not.toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Anything we could share here' }));
    expect(previewShown()).toBeNull();
    await act(async () => late.resolve(houseDoc('plans/week.md', 'The week')));
    expect(previewShown()).toBeNull();
  });

  it('opening Replies drops a read in flight (item 7)', async () => {
    const late = deferred<unknown>();
    let calls = 0;
    mount(base({ householdSearch: { q: 'plans', scope: 'everything', results: [hit('thread', 'threads/plans', 'Plans')] }, householdRead: ((p: string) => (++calls === 1 ? late.promise : houseDoc(p, 'Plans', A, { replies: [reply(1)] }))) as never }));
    openPicker();
    typeIn('plans');
    fireEvent.click(await option(/Plans/));
    fireEvent.click(screen.getByRole('button', { name: 'Replies ›' }));
    expect(await screen.findAllByRole('option')).toHaveLength(1);
    await act(async () => late.resolve(houseDoc('threads/plans', 'Plans')));
    expect(previewShown()).toBeNull();
  });

  it('going back drops a read in flight (item 7)', async () => {
    mount(base({ householdSearch: { q: 'plans', scope: 'everything', results: [hit('thread', 'threads/plans', 'Plans')] }, householdRead: ((p: string) => houseDoc(p, 'Plans', A, { replies: [reply(1)] })) as never }));
    openPicker();
    typeIn('plans');
    await option(/Plans/);
    fireEvent.keyDown(search(), { key: 'ArrowRight' });
    const r = await option(/#1/);
    fireEvent.click(r);
    fireEvent.click(screen.getByRole('button', { name: '‹ Back' }));
    await act(async () => undefined);
    expect(previewShown()).toBeNull();
  });

  it("a step's task title comes from its follow; a failed queue read blocks nothing (item 8)", async () => {
    mount(
      base({
        queue: (() => reject(500)) as never,
        citationFollow: ((_id: string, c: string) =>
          followOk(c, { label: 'step 195.1 build of task #195 (house/strut), ready', opens: queueOpens('step', 195, { act: '195.1' }), content: 'Step 195.1 build of task #195 The picker\nHolder: Lily · ready' })) as never,
      }),
    );
    openPicker();
    typeIn('195.1');
    fireEvent.click(await option('195.1 build · The picker'));
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:step/195.1`);
    expect((insertButton() as HTMLButtonElement).disabled).toBe(false);
  });

  it("a removed step with no title anywhere and a failed queue read still inserts (item 8)", async () => {
    mount(
      base({
        queue: (() => reject(500)) as never,
        citationFollow: ((_id: string, c: string) =>
          followOk(c, { label: 'step 195.9 of task #195 (house/strut), removed', opens: queueOpens('step', 195, { act: '195.9' }), notices: [{ reason: 'step_removed_by_edit', to: null, words: 'removed by a layer edit' }], content: 'removed by a layer edit' })) as never,
      }),
    );
    openPicker();
    typeIn('195.9');
    fireEvent.click(await option(/195\.9/));
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:step/195.9`);
    expect((insertButton() as HTMLButtonElement).disabled).toBe(false);
  });

  it("a question's decision and task title come from its follow; failed queue and question reads block nothing (item 8)", async () => {
    mount(
      base({
        queue: (() => reject(500)) as never,
        queueQuestion: (() => reject(500)) as never,
        citationFollow: ((_id: string, c: string) =>
          followOk(c, {
            label: 'question 50.8/q1 of task #50 (house/strut), open',
            opens: queueOpens('question', 50, { question: '50.8/q1' }),
            content: 'Question 50.8/q1 on step 50.8 of task #50 Fifty\nAsked by Lily · to Andrew · open\nDecision: Which way\nLean: left',
          })) as never,
      }),
    );
    openPicker();
    typeIn('50.8/q1');
    fireEvent.click(await option('50.8/q1 Which way · Fifty'));
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:question/50.8/q1`);
    expect((insertButton() as HTMLButtonElement).disabled).toBe(false);
  });
});

describe('no "+" beside an input that is disabled (client#47)', () => {
  // The "+" drawn beside this input itself: a child of the wrapper around the input's own box.
  const plusBeside = (el: HTMLElement) => Array.from((el.closest('label') ?? el).parentElement!.parentElement!.children).find((c) => c.matches('button[aria-label="Add a citation"]')) ?? null;

  it("Settings' shared TextArea shows its \"+\" only while it can be typed in", () => {
    installApi(base());
    const { rerender } = render(
      <Frame subject={HOUSE}>
        <TextArea cite label="Words" value="" onChange={() => undefined} />
      </Frame>,
    );
    expect(plusBeside(screen.getByLabelText('Words'))).not.toBeNull();
    rerender(
      <Frame subject={HOUSE}>
        <TextArea cite label="Words" value="" onChange={() => undefined} disabled />
      </Frame>,
    );
    expect(plusBeside(screen.getByLabelText('Words'))).toBeNull();
  });

  it('WithCite hides its "+" while disabled, and an open picker closes with it', () => {
    installApi(base());
    const at = (disabled: boolean) => (
      <WithCite value="" onChange={() => undefined} disabled={disabled}>
        <textarea aria-label="words" value="" onChange={() => undefined} disabled={disabled} />
      </WithCite>
    );
    const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    const frame = (n: ReactNode) => (
      <QueryClientProvider client={client}>
        <SubjectContext.Provider value={HOUSE}>{n}</SubjectContext.Provider>
      </QueryClientProvider>
    );
    const { rerender } = render(frame(at(false)));
    expect(plusBeside(box('words'))).not.toBeNull();
    openPicker();
    rerender(frame(at(true)));
    expect(plusBeside(box('words'))).toBeNull();
    expect(screen.queryByRole('dialog', { name: 'Add a citation' })).toBeNull();
  });
});

describe('properties (CLAUDE.md: an audience rule tested as a property)', () => {
  // A small seeded generator, so a failing round can be replayed.
  const gen = (seed: number) => (n: number) => {
    seed = (seed * 1103515245 + 12345) % 2147483648;
    return seed % n;
  };
  const rejectWith = (status: number) => Promise.reject(new RequestFailed(status, { kind: 'test', meaning: `refused ${status}`, request_id: 't' }));
  const OUTCOMES = ['ok', 'ok', 403, 404, 410, 401, 408, 429, 500, 'unresolved'] as const;
  type Outcome = (typeof OUTCOMES)[number];
  const isGone = (o: Outcome) => o === 403 || o === 404 || o === 410 || o === 'unresolved';

  async function recentView(plan: { ref: number; out: Outcome }[]) {
    cleanup();
    localStorage.clear();
    for (const p of [...plan].reverse()) remember('a1', SRV, { citation: `lily@${SRV}:bookmark/${p.ref}`, title: `Stored ${p.ref}`, scope: 'resident:lily' });
    mount(
      base({
        citationFollow: ((_id: string, c: string) => {
          const p = plan.find((x) => c.endsWith(`:bookmark/${x.ref}`));
          if (!p) return rejectWith(404);
          if (p.out === 'ok') return followOk(c, { label: `Bookmark ${p.ref}`, content: null, opens: opensOf({ kind: 'bookmark', ref: String(p.ref), scope: 'lily' }) });
          if (p.out === 'unresolved') return followNo('private_to_her', 'private to her', c);
          return rejectWith(p.out);
        }) as never,
      }),
      HER,
    );
    openPicker();
    // Settled once every entry is accounted for: shown, counted gone or counted unchecked.
    const gone = plan.filter((p) => isGone(p.out)).length;
    const unchecked = plan.filter((p) => p.out !== 'ok' && !isGone(p.out)).length;
    await waitFor(() => {
      const t = document.body.textContent ?? '';
      expect(screen.queryByText('Checking your recent citations…')).toBeNull();
      expect(screen.queryAllByRole('option')).toHaveLength(plan.filter((p) => p.out === 'ok').length);
      if (gone > 0) expect(t).toContain(`${gone} recent ${gone === 1 ? 'citation is' : 'citations are'} no longer available`);
      if (unchecked > 0) expect(t).toContain(`${unchecked} recent ${unchecked === 1 ? "citation couldn't" : "citations couldn't"} be checked`);
    });
    const text = document.body.textContent ?? '';
    return {
      rows: screen.queryAllByRole('option').map((o) => o.textContent),
      stored: loadRecent('a1', SRV).map((e) => e.citation),
      leaked: plan.filter((p) => p.out !== 'ok' && text.includes(`Stored ${p.ref}`)).map((p) => p.ref),
      text,
    };
  }

  it('Recent: what it shows equals what it shows with every entry it may not read removed; it deletes only the gone and never shows their titles', async () => {
    const rand = gen(195);
    for (let round = 0; round < 10; round += 1) {
      const plan = Array.from({ length: 1 + rand(5) }, (_, i) => ({ ref: i + 1, out: OUTCOMES[rand(OUTCOMES.length)] }));
      const full = await recentView(plan);
      const reachable = await recentView(plan.filter((p) => p.out === 'ok'));
      expect(full.rows, `round ${round}: ${JSON.stringify(plan)}`).toEqual(reachable.rows);
      expect(full.leaked).toEqual([]);
      expect(full.stored.sort()).toEqual(plan.filter((p) => !isGone(p.out)).map((p) => `lily@${SRV}:bookmark/${p.ref}`).sort());
    }
  });

  it("the reach filter: a housemate's documents listed equal those not held, in the same view as with the held removed; held ones only counted", async () => {
    const rand = gen(4887);
    const REACH = ['open', 'promotable', 'held'] as const;
    async function view(docs: { path: string; reach: (typeof REACH)[number] }[]) {
      cleanup();
      mount(
        base({
          search: ((id: string, q: string, scope: string) => ({ q, scope, results: id === 'r2' ? docs.map((d) => ({ type: 'document', ref: { path: d.path }, title: `Doc ${d.path}`, snippet: '', at: null, score: 1 })) : [] })) as never,
          householdReach: ((_id: string, paths: string[]) => ({ documents: paths.map((p) => { const d = docs.find((x) => x.path === p)!; return { path: p, commit: d.reach === 'held' ? null : C2, reach: d.reach }; }) })) as never,
        }),
        HER,
      );
      openPicker();
      fireEvent.click(screen.getByRole('button', { name: 'This workspace' }));
      typeIn('doc');
      await waitFor(() => expect(screen.queryByText('Searching…')).toBeNull());
      await new Promise((r) => setTimeout(r, 10));
      return { rows: screen.queryAllByRole('option').map((o) => o.textContent), text: document.body.textContent ?? '' };
    }
    for (let round = 0; round < 8; round += 1) {
      const docs = Array.from({ length: 1 + rand(5) }, (_, i) => ({ path: `design/d${i}.md`, reach: REACH[rand(3)] }));
      const full = await view(docs);
      const shareable = await view(docs.filter((d) => d.reach !== 'held'));
      expect(full.rows, `round ${round}: ${JSON.stringify(docs)}`).toEqual(shareable.rows);
      for (const d of docs.filter((x) => x.reach === 'held')) expect(full.text).not.toContain(`Doc ${d.path}`);
      const held = docs.filter((d) => d.reach === 'held').length;
      if (held > 0) expect(full.text).toContain(`${held} ${held === 1 ? "document can't" : "documents can't"} be shared here`);
    }
  });
});

describe('round 3 (195.10 at 057cf688): tasks by title, what a result is, and reads not yet made or failed', () => {
  const refuse = (status: number) => Promise.reject(new RequestFailed(status, { kind: 'test', meaning: `refused ${status}`, request_id: 't' }));
  const never = () => new Promise<never>(() => undefined);
  const taskFollow = ((_id: string, c: string) => followOk(c, { label: 'task #195 The picker (house/strut), open', opens: queueOpens('task', 195), content: 'Task #195 The picker' })) as never;

  it('example 36 (item 1): the Tasks chip with words filters the queue read by title, runs no text search, and its row follows', async () => {
    const houseSearch = vi.fn(() => ({ q: 'picker', scope: 'everything', results: [] }));
    const follow = vi.fn(taskFollow as (id: string, c: string) => unknown);
    mount(base({ householdSearch: houseSearch as never, citationFollow: follow as never }));
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'Tasks' }));
    typeIn('picker');
    fireEvent.click(await option('#195 The picker'));
    expect(screen.queryByRole('option', { name: /#55/ })).toBeNull();
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:task/195`);
    expect(follow).toHaveBeenCalledWith('r1', 'house/strut:task/195');
    expect(houseSearch).not.toHaveBeenCalled();
    fireEvent.click(insertButton());
    expect(setter).toHaveBeenCalledWith('box', `house/strut@${SRV}:task/195`);
  });

  it('example 36 (item 1): in her Chat too, the Tasks chip with words searches nothing of hers', async () => {
    const search = vi.fn(bySearchScope({ q: '', scope: 'everything', results: [] }) as (id: string, q: string, s: string) => unknown);
    mount(base({ search: search as never }), HER);
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'Tasks' }));
    typeIn('old');
    expect(await option('#55 Old work')).toBeTruthy();
    expect(screen.queryByRole('option', { name: /#195/ })).toBeNull();
    expect(search).not.toHaveBeenCalled();
  });

  it('example 36 (item 1): no task title matching says "Nothing found."', async () => {
    mount(base());
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'Tasks' }));
    typeIn('nowhere');
    expect(await screen.findByText('Nothing found.')).toBeTruthy();
    expect(screen.queryAllByRole('option')).toHaveLength(0);
  });

  it('example 36 (item 1): a failed queue read with words typed says why, not "Nothing found.", and Retry lists the match', async () => {
    let down = true;
    mount(base({ queue: (() => (down ? refuse(500) : { tasks: [{ number: 195, title: 'The picker', status: 'open' }] })) as never }));
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'Tasks' }));
    typeIn('picker');
    expect(await screen.findByText(/The queue could not be read: the server answered with an error \(500\)\./)).toBeTruthy();
    expect(screen.queryByText('Nothing found.')).toBeNull();
    down = false;
    fireEvent.click(within(screen.getByRole('alert')).getByRole('button', { name: 'Retry' }));
    expect(await option('#195 The picker')).toBeTruthy();
  });

  it('example 37 (item 2): each search result says its kind, its workspace and its date where the hit has one; never a guessed date', async () => {
    mount(
      base({
        householdSearch: { q: 'river', scope: 'everything', results: [hit('thread', 'threads/river', 'River thread'), { ...hit('document', 'plans/river.md', 'River plan'), at: '2026-11-02T09:00:00Z' }] },
        search: ((id: string, q: string, scope: string) => {
          if (id !== 'r1') return { q, scope, results: scope === 'records' ? [{ type: 'document', ref: { path: 'design/sea.md' }, title: 'Scarlett sea', snippet: '', at: '2026-10-30T09:00:00Z', score: 1 }] : [] };
          const results =
            scope === 'letters'
              ? [{ type: 'letter', ref: { number: 2 }, title: 'River letter', snippet: '', at: '2026-10-27T12:00:00Z', score: null }]
              : [
                  { type: 'bookmark', ref: { number: 1 }, title: 'River mark', snippet: '', at: '2026-10-26T12:00:00Z', score: 1 },
                  { type: 'document', ref: { path: 'design/river.md' }, title: 'River doc', snippet: '', at: null, score: 1 },
                  { type: 'transcript', ref: { session_key: 's', turn_ref: 't', cursor: 'c' }, title: 'River talk', snippet: 'we spoke', at: '2026-10-25T08:00:00Z', score: 1, domain: null },
                  { type: 'scene', ref: { day: '2026-10-24', id: null, path: 'scenes/x.md' }, title: 'River scene', snippet: '', at: null, score: 1 },
                ];
          return { q, scope, results };
        }) as never,
        householdReach: { documents: [{ path: 'design/sea.md', commit: C2, reach: 'promotable' }] },
      }),
      HER,
    );
    openPicker();
    typeIn('river');
    expect(await factsOf('River mark')).toBe('Bookmark · Lily · 2026-10-26');
    expect(await factsOf('River doc')).toBe('Document · Lily');
    expect(await factsOf('River letter')).toBe('Letter · Lily · 2026-10-27');
    expect(await factsOf(/River talk/)).toBe('Transcript turn · Lily · 2026-10-25');
    expect(await factsOf('River scene')).toBe('Scene · Lily');
    // With the filter on in her Chat, a house thread says it is the house's, and a housemate's document whose.
    fireEvent.click(screen.getByRole('button', { name: 'This workspace' }));
    expect(await factsOf('River thread')).toBe('Thread · The house');
    expect(await factsOf('River plan')).toBe('Document · The house · 2026-11-02');
    // A housemate's document carries the date its hit answered (195.10 round 4, item 1).
    expect(await factsOf('Scarlett sea')).toBe('Document · Scarlett · 2026-10-30');
  });

  it('example 37 (item 2): Recent rows say their kind and workspace; a typed number and a task row theirs', async () => {
    remember('a1', SRV, { citation: `house/strut@${SRV}:doc/plans/week.md`, title: 'Week', scope: 'house' });
    mount(base({ householdRead: ((p: string) => houseDoc(p, 'The week')) as never, citationFollow: taskFollow }));
    openPicker();
    expect(await factsOf('The week')).toBe('Document · The house');
    typeIn('195');
    expect(await factsOf(/#195/)).toBe('Task · The house');
    typeIn('');
    fireEvent.click(screen.getByRole('button', { name: 'Tasks' }));
    expect(await factsOf('#55 Old work')).toBe('Task · The house');
  });

  it('example 37 (item 2): a reply says it is a reply in the house, with its date', async () => {
    mount(base({ householdSearch: { q: 'plans', scope: 'everything', results: [hit('thread', 'threads/plans', 'Plans')] }, householdRead: ((p: string) => houseDoc(p, 'Plans', A, { replies: [reply(1)] })) as never }));
    openPicker();
    typeIn('plans');
    await option(/Plans/);
    fireEvent.click(screen.getByRole('button', { name: 'Replies ›' }));
    expect(await factsOf(/#1 · Scarlett/)).toBe('Reply · The house · 2026-10-26');
  });

  it('example 38 (item 3): while the residents read is pending, words typed say "Searching…", never "Nothing found."', async () => {
    mount(base({ residents: never as never }));
    openPicker();
    typeIn('week');
    expect(await screen.findByText('Searching…')).toBeTruthy();
    await new Promise((r) => setTimeout(r, 20));
    expect(screen.getByText('Searching…')).toBeTruthy();
    expect(screen.queryByText('Nothing found.')).toBeNull();
  });

  it('example 38 (item 3): while the house read is pending, a typed number and the Tasks chip say "Searching…", and nothing claims the house has no name', async () => {
    mount(base({ householdShelf: never as never, citationFollow: taskFollow }));
    openPicker();
    typeIn('195');
    expect(await screen.findByText('Searching…')).toBeTruthy();
    typeIn('');
    fireEvent.click(screen.getByRole('button', { name: 'Tasks' }));
    expect(await screen.findByText('Searching…')).toBeTruthy();
    await new Promise((r) => setTimeout(r, 20));
    expect(screen.queryAllByRole('option')).toHaveLength(0);
    expect(screen.queryByText('Nothing found.')).toBeNull();
    expect(screen.queryByText('This house has no name for citations yet')).toBeNull();
  });

  it("example 38 (item 3): beside a housemate's failed search, only the failure: no \"Nothing found.\"", async () => {
    mount(base({ search: ((id: string, q: string, scope: string) => (id === 'r2' ? refuse(500) : { q, scope, results: [] })) as never }), HER);
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'This workspace' }));
    typeIn('week');
    expect(await screen.findByText(/Scarlett's documents could not be read/)).toBeTruthy();
    expect(screen.queryByText('Nothing found.')).toBeNull();
  });

  it('example 38 (item 3, sweep): filter on with the residents read failed, housemates went unsearched: only that failure, no "Nothing found."', async () => {
    mount(base({ residents: (() => refuse(500)) as never }), HER);
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'This workspace' }));
    typeIn('week');
    expect(await screen.findByText(/Your residents could not be read/)).toBeTruthy();
    await waitFor(() => expect(screen.queryByText('Searching…')).toBeNull());
    expect(screen.queryByText('Nothing found.')).toBeNull();
  });

  it('example 38 (item 3): a search that answered nothing still says "Nothing found."', async () => {
    mount(base());
    openPicker();
    typeIn('week');
    expect(await screen.findByText('Nothing found.')).toBeTruthy();
  });

  it("example 38 (item 3, sweep): while the account read is pending, words typed say \"Searching…\" and no read can claim this server's name isn't set", async () => {
    mount(base({ me: never as never, householdSearch: { q: 'week', scope: 'everything', results: [hit('document', 'plans/week.md', 'The week')] }, householdRead: ((p: string) => houseDoc(p, 'The week')) as never }));
    openPicker();
    typeIn('week');
    expect(await screen.findByText('Searching…')).toBeTruthy();
    await new Promise((r) => setTimeout(r, 20));
    expect(screen.queryAllByRole('option')).toHaveLength(0);
    expect(screen.queryByText(/this server's name isn't set/)).toBeNull();
  });

  it('example 38 (item 3, sweep): while the account read is pending, Recent says it is checking, never that it is off', async () => {
    mount(base({ me: never as never }));
    openPicker();
    expect(await screen.findByText('Checking your recent citations…')).toBeTruthy();
    expect(screen.queryByText(/Recent is off/)).toBeNull();
  });

  it("example 38 (item 3, sweep): with the account read failed, a result says that failure, never that this server's name isn't set", async () => {
    mount(base({ me: (() => refuse(500)) as never, householdSearch: { q: 'week', scope: 'everything', results: [hit('document', 'plans/week.md', 'The week')] }, householdRead: ((p: string) => houseDoc(p, 'The week')) as never }));
    openPicker();
    typeIn('week');
    fireEvent.click(await option(/The week/));
    expect(await screen.findByText("Couldn't read your account: the server answered with an error (500)")).toBeTruthy();
    expect(screen.queryByText(/this server's name isn't set/)).toBeNull();
    expect((insertButton() as HTMLButtonElement).disabled).toBe(true);
  });

  it("example 38 (item 4): a typed number failed by the house's read reads again when the house's Retry succeeds", async () => {
    let down = true;
    mount(base({ householdShelf: (() => (down ? refuse(500) : { slug: 'strut', contract: '', total: 0, from: 0, next: null, threads: [], documents: [] })) as never, citationFollow: taskFollow }));
    openPicker();
    typeIn('195');
    expect((await screen.findAllByText("Couldn't read the house: the server answered with an error (500)")).length).toBeGreaterThan(0);
    down = false;
    fireEvent.click(within(screen.getByRole('alert')).getByRole('button', { name: 'Retry' }));
    fireEvent.click(await option('#195 The picker'));
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:task/195`);
  });

  it('example 38 (item 4): selecting again a row whose read failed unchecked runs the read again', async () => {
    let down = true;
    const read = vi.fn((p: string) => (down ? refuse(503) : houseDoc(p, 'The week')));
    mount(base({ householdSearch: { q: 'week', scope: 'everything', results: [hit('document', 'plans/week.md', 'The week')] }, householdRead: read as never }));
    openPicker();
    typeIn('week');
    fireEvent.click(await option(/The week/));
    expect(await screen.findByText(/Couldn't read it: /)).toBeTruthy();
    down = false;
    fireEvent.click(await option(/The week/));
    expect((await preview()).textContent).toMatch(/^house\/strut@oneiroi\.example:doc\/plans\/week\.md@a{40}$/);
    expect(read).toHaveBeenCalledTimes(2);
  });

  it('example 38 (item 4): selecting again a typed number whose follow failed unchecked follows again, and its row says the new answer', async () => {
    let down = true;
    mount(base({ citationFollow: ((id: string, c: string) => (down ? refuse(502) : (taskFollow as (i: string, c: string) => unknown)(id, c))) as never }));
    openPicker();
    typeIn('195');
    const row = await option(/task 195/);
    expect(within(row).getByText(/Couldn't read it: /)).toBeTruthy();
    down = false;
    fireEvent.click(row);
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:task/195`);
    expect(await option('#195 The picker')).toBeTruthy();
  });

  it("example 38 (item 4): a confirmed or refused read is not run again by selecting it again", async () => {
    const read = vi.fn((p: string) => houseDoc(p, 'The week'));
    mount(base({ householdSearch: { q: 'week', scope: 'everything', results: [hit('document', 'plans/week.md', 'The week')] }, householdRead: read as never }));
    openPicker();
    typeIn('week');
    fireEvent.click(await option(/The week/));
    await preview();
    fireEvent.click(await option(/The week/));
    await new Promise((r) => setTimeout(r, 10));
    expect(read).toHaveBeenCalledTimes(1);
  });

  it("example 38 (item 5): a house input with the residents read failed: a typed number gives that read's reason, unchecked", async () => {
    mount(base({ residents: (() => refuse(500)) as never, citationFollow: taskFollow }));
    openPicker();
    typeIn('195');
    const row = await option(/task 195/);
    expect(within(row).getByText("Couldn't read your residents: the server answered with an error (500)")).toBeTruthy();
    expect(screen.queryByText("This result can't be cited here")).toBeNull();
  });

  it("example 38 (item 5): a house input with the residents read failed counts Recent's queue entries unchecked, and keeps them", async () => {
    remember('a1', SRV, { citation: `house/strut@${SRV}:task/195`, title: 'The picker', scope: 'house' });
    mount(base({ residents: (() => refuse(500)) as never, citationFollow: taskFollow }));
    openPicker();
    expect(await screen.findByText(/1 recent citation couldn't be checked/)).toBeTruthy();
    expect(loadRecent('a1', SRV)).toHaveLength(1);
  });

  it("example 38 (item 5): with no resident at all, a typed number says A9's words", async () => {
    mount(base({ residents: [] as never, me: { account_id: 'a1', email: 'w@x', residents: [], server: SRV } }));
    openPicker();
    typeIn('195');
    const row = await option(/task 195/);
    expect(within(row).getByText("Can't look up queue numbers here")).toBeTruthy();
  });
});

describe('round 4 (195.10 at bedda72d): what each hit really is, and every field it carries', () => {
  // A noun hit as her search answers it (test/oneiroi_web/citation_picker_follow_routes_test.exs pins the shape):
  // typed a document, its path the noun's, one hit per matching name, observation or summary.
  const nounHit = (id: string, name: string, text: string) => ({ type: 'document', ref: { path: `noun/${id}` }, title: name, snippet: text, at: '2026-10-26T12:00:00Z', score: null });
  const doc = (path: string, title: string, at: string | null = null) => ({ type: 'document', ref: { path }, title, snippet: '', at, score: 1 });
  const N1 = 'de976127-1efc-4465-b4a5-8b82be0252a6';
  const gen = (seed: number) => (n: number) => {
    seed = (seed * 1103515245 + 12345) % 2147483648;
    return seed % n;
  };

  it('item 2 (a): her search answering a noun twice beside a real document lists only the document', async () => {
    mount(base({ search: bySearchScope({ q: 'heron', scope: 'everything', results: [doc('design/heron.md', 'Heron notes'), nounHit(N1, 'Heron', 'Heron'), nounHit(N1, 'Heron', 'The heron fished at dawn')] }) }), HER);
    openPicker();
    typeIn('heron');
    await option(/Heron notes/);
    expect(screen.getAllByRole('option')).toHaveLength(1);
    expect(screen.queryByText('The heron fished at dawn')).toBeNull();
  });

  it('item 2 (b): a search answering only noun hits says "Nothing found."', async () => {
    mount(base({ search: bySearchScope({ q: 'heron', scope: 'everything', results: [nounHit(N1, 'Heron', 'Heron'), nounHit(N1, 'Heron', 'The heron fished at dawn')] }) }), HER);
    openPicker();
    typeIn('heron');
    expect(await screen.findByText('Nothing found.')).toBeTruthy();
    expect(screen.queryAllByRole('option')).toHaveLength(0);
  });

  it("item 2 (c): filter on, a housemate's noun hit is neither sent to the reach read nor counted as held", async () => {
    const asked: string[][] = [];
    mount(
      base({
        search: ((id: string, q: string, scope: string) => ({ q, scope, results: id === 'r2' && scope === 'records' ? [doc('design/sea.md', 'Scarlett sea'), nounHit(N1, 'Heron', 'Heron'), nounHit(N1, 'Heron', 'The heron')] : [] })) as never,
        // As the server answers: a path with no file is held.
        householdReach: ((_id: string, paths: string[]) => {
          asked.push(paths);
          return { documents: paths.map((p) => (p.startsWith('noun/') ? { path: p, commit: null, reach: 'held' } : { path: p, commit: C2, reach: 'promotable' })) };
        }) as never,
      }),
      HER,
    );
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'This workspace' }));
    typeIn('heron');
    await option(/Scarlett sea/);
    expect(asked).toEqual([['design/sea.md']]);
    expect(screen.queryByText(/can't be shared here/)).toBeNull();
    expect(screen.getAllByRole('option')).toHaveLength(1);
  });

  it('item 2 (c): a housemate with only noun hits is not asked the reach read at all', async () => {
    const reach = vi.fn(() => ({ documents: [] }));
    mount(base({ search: ((id: string, q: string, scope: string) => ({ q, scope, results: id === 'r2' ? [nounHit(N1, 'Heron', 'Heron')] : [] })) as never, householdReach: reach as never }), HER);
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'This workspace' }));
    typeIn('heron');
    expect(await screen.findByText('Nothing found.')).toBeTruthy();
    expect(reach).not.toHaveBeenCalled();
    expect(screen.queryByText(/can't be shared here/)).toBeNull();
  });

  it('item 2, as a property: noun hits mixed into her search and each housemate\'s change nothing listed, asked or counted', async () => {
    const rand = gen(19510);
    const REACH = ['open', 'promotable', 'held'] as const;
    type Hit = { path: string; reach?: (typeof REACH)[number]; noun?: boolean };
    async function view(mine: Hit[], theirs: Hit[]) {
      cleanup();
      const asked: string[] = [];
      const shape = (h: Hit) => (h.noun ? nounHit(h.path, `Noun ${h.path}`, `seen ${h.path}`) : doc(h.path, `Doc ${h.path}`, '2026-10-29T00:00:00Z'));
      mount(
        base({
          search: ((id: string, q: string, scope: string) => ({ q, scope, results: scope === 'letters' ? [] : (id === 'r1' ? mine : theirs).map(shape) })) as never,
          householdReach: ((_id: string, paths: string[]) => {
            asked.push(...paths);
            return { documents: paths.map((p) => { const d = theirs.find((x) => !x.noun && x.path === p); return d && d.reach !== 'held' ? { path: p, commit: C2, reach: d.reach } : { path: p, commit: null, reach: 'held' }; }) };
          }) as never,
        }),
        HER,
      );
      openPicker();
      fireEvent.click(screen.getByRole('button', { name: 'This workspace' }));
      typeIn('doc');
      await waitFor(() => expect(screen.queryByText('Searching…')).toBeNull());
      await new Promise((r) => setTimeout(r, 10));
      const ids = screen.queryAllByRole('option').map((o) => o.id);
      expect(new Set(ids).size).toBe(ids.length);
      return { rows: screen.queryAllByRole('option').map((o) => o.textContent), text: document.body.textContent ?? '', asked };
    }
    const hits = (prefix: string) => {
      const out: Hit[] = [];
      for (let i = 0; i < 1 + rand(4); i += 1) {
        if (rand(2) === 0) {
          const id = `${prefix}${rand(2)}`;
          for (let k = 0; k <= rand(2); k += 1) out.push({ path: id, noun: true });
        } else out.push({ path: `design/${prefix}${i}.md`, reach: REACH[rand(3)] });
      }
      return out;
    };
    for (let round = 0; round < 8; round += 1) {
      const mine = hits('m');
      const theirs = hits('t');
      const full = await view(mine, theirs);
      const plain = await view(mine.filter((h) => !h.noun), theirs.filter((h) => !h.noun));
      expect(full.rows, `round ${round}: ${JSON.stringify({ mine, theirs })}`).toEqual(plain.rows);
      expect(full.asked.some((p) => p.startsWith('noun/'))).toBe(false);
      expect(full.text).not.toContain('Noun ');
      const held = theirs.filter((h) => !h.noun && h.reach === 'held').length;
      if (held > 0) expect(full.text).toContain(`${held} ${held === 1 ? "document can't" : "documents can't"} be shared here`);
      else expect(full.text).not.toContain("be shared here");
    }
  });

  // A reply hit as the house search answers it (the routes test pins it): typed a thread, kind reply, its own unit and a citation of the reply.
  const replyHit = (n: number, snippet: string) => ({ type: 'thread' as const, kind: 'reply', path: 'threads/plans', title: 'Plans', author: "Lily's witness", at: '2026-10-27T08:00:00Z', snippet, unit: `thread/plans/${n}`, citation: `house/strut:thread/plans/${n}@${'e'.repeat(12)}`, revision: 'e'.repeat(40) });
  const threadHit = { ...hit('thread', 'threads/plans', 'Plans'), unit: 'thread/plans' };

  it('sweep: a reply hit is listed as the reply, its own row, and inserts the reply pinned at the read made now', async () => {
    const read = vi.fn((path: string) => houseDoc(path, 'Plans', A, { replies: [reply(1), reply(2, 'Wren', 'Heron tea.')] }));
    mount(base({ householdSearch: { q: 'heron', scope: 'everything', results: [threadHit, replyHit(1, 'Bring the heron lens.'), replyHit(2, 'Heron tea.')] }, householdRead: read as never }));
    openPicker();
    typeIn('heron');
    await option(/Plans · #2/);
    const opts = screen.getAllByRole('option');
    expect(opts).toHaveLength(3);
    expect(new Set(opts.map((o) => o.id)).size).toBe(3);
    expect(within(opts[0]).getByTestId('row-facts').textContent).toBe('Thread · The house');
    expect(within(opts[1]).getByTestId('row-facts').textContent).toBe('Reply · The house · 2026-10-27');
    expect(within(opts[2]).getByTestId('row-facts').textContent).toBe('Reply · The house · 2026-10-27');
    // Only the thread's own row opens its replies.
    expect(within(opts[0]).queryByText(/Replies ›/)).toBeTruthy();
    expect(within(opts[2]).queryByText(/Replies ›/)).toBeNull();
    fireEvent.click(opts[2]);
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:thread/plans/2@${A}`);
    expect(screen.getByRole('region', { name: 'Preview' }).textContent).toContain('Plans · #2 · Wren · Heron tea.');
    expect(read).toHaveBeenCalledTimes(1);
    fireEvent.click(insertButton());
    expect(setter).toHaveBeenCalledWith('box', `house/strut@${SRV}:thread/plans/2@${A}`);
  });

  it('sweep: a reply hit the read no longer has fails in words and inserts nothing', async () => {
    mount(base({ householdSearch: { q: 'heron', scope: 'everything', results: [replyHit(3, 'Gone now.')] }, householdRead: ((path: string) => houseDoc(path, 'Plans', A, { replies: [reply(1)] })) as never }));
    openPicker();
    typeIn('heron');
    fireEvent.click(await option(/Plans · #3/));
    expect(await screen.findByText("This reply isn't in the thread as it stands now")).toBeTruthy();
    expect((insertButton() as HTMLButtonElement).disabled).toBe(true);
  });

  it("sweep: a reply hit whose citation names another thread's reply is not confirmed", async () => {
    const other = { ...replyHit(1, 'Elsewhere.'), citation: `house/strut:thread/other/1@${'e'.repeat(12)}` };
    mount(base({ householdSearch: { q: 'heron', scope: 'everything', results: [other] }, householdRead: ((path: string) => houseDoc(path, 'Plans', A, { replies: [reply(1)] })) as never }));
    openPicker();
    typeIn('heron');
    fireEvent.click(await option(/Plans · #1/));
    await waitFor(() => expect(screen.queryByText('Reading…')).toBeNull());
    expect(screen.queryByTestId('citation-preview')).toBeNull();
    expect((insertButton() as HTMLButtonElement).disabled).toBe(true);
  });
  it('195.8/q3: a classified thread with its own hit and two reply hits lists one thread row, never two', async () => {
    mount(base({ householdSearch: { q: 'heron', scope: 'everything', results: [replyHit(1, 'Bring the heron lens.'), threadHit, replyHit(2, 'Heron tea.')] }, householdRead: ((path: string) => houseDoc(path, 'Plans', A, { replies: [reply(1), reply(2)] })) as never }));
    openPicker();
    typeIn('heron');
    await option(/Plans · #2/);
    const opts = screen.getAllByRole('option');
    expect(opts.map((o) => titleOf(o))).toEqual(["Plans · #1 · Lily's witness", 'Plans', "Plans · #2 · Lily's witness"]);
    expect(new Set(opts.map((o) => o.id)).size).toBe(3);
    for (const n of [1, 2]) {
      fireEvent.click(await option(new RegExp(`Plans · #${n}`)));
      expect((await preview()).textContent).toBe(`house/strut@${SRV}:thread/plans/${n}@${A}`);
    }
  });

  it('example 39 (195.8/q3): an unclassified thread whose word is only in a reply lists its thread, undated, before the reply; both insert', async () => {
    const legacy = { ...replyHit(1, 'An osprey dove.'), state: 'unclassified' };
    const read = vi.fn((path: string) => houseDoc(path, 'Plans', A, { replies: [reply(1, 'Scarlett', 'An osprey dove.')] }));
    mount(base({ householdSearch: { q: 'osprey', scope: 'everything', results: [legacy] }, householdRead: read as never }));
    openPicker();
    typeIn('osprey');
    await option(/Plans · #1/);
    const opts = screen.getAllByRole('option');
    expect(opts.map((o) => titleOf(o))).toEqual(['Plans', "Plans · #1 · Lily's witness"]);
    expect(within(opts[0]).getByTestId('row-facts').textContent).toBe('Thread · The house');
    expect(opts[0].textContent).not.toContain('An osprey dove.');
    expect(within(opts[1]).getByTestId('row-facts').textContent).toBe('Reply · The house · 2026-10-27');
    expect(new Set(opts.map((o) => o.id)).size).toBe(2);
    // The thread row is a thread's: it inserts the thread and opens its replies.
    fireEvent.click(opts[0]);
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:thread/plans@${A}`);
    fireEvent.click(opts[1]);
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:thread/plans/1@${A}`);
    fireEvent.click(insertButton());
    expect(setter).toHaveBeenCalledWith('box', `house/strut@${SRV}:thread/plans/1@${A}`);
  });

  it('example 39 (195.8/q3): the listed thread opens its replies like any thread row', async () => {
    mount(base({ householdSearch: { q: 'osprey', scope: 'everything', results: [replyHit(1, 'An osprey dove.')] }, householdRead: ((path: string) => houseDoc(path, 'Plans', A, { replies: [reply(1), reply(2)] })) as never }));
    openPicker();
    typeIn('osprey');
    const opts = [await option('Plans'), await option(/Plans · #1/)];
    expect(within(opts[1]).queryByText('Replies ›')).toBeNull();
    fireEvent.click(within(opts[0]).getByText('Replies ›'));
    expect(await screen.findByText(/Replies of Plans/)).toBeTruthy();
    await waitFor(() => expect(screen.getAllByRole('option')).toHaveLength(2));
  });

  it('195.8/q3: in a named house a reply hit that carries no citation of its own takes its number from the unit and still inserts', async () => {
    const bare = { ...replyHit(2, 'Heron tea.'), citation: undefined };
    mount(base({ householdSearch: { q: 'heron', scope: 'everything', results: [bare] }, householdRead: ((path: string) => houseDoc(path, 'Plans', A, { replies: [reply(1), reply(2)] })) as never }));
    openPicker();
    typeIn('heron');
    fireEvent.click(await option(/Plans · #2/));
    expect((await preview()).textContent).toBe(`house/strut@${SRV}:thread/plans/2@${A}`);
  });

  it("195.8/q3: a reply hit whose citation names another reply of the same thread inserts nothing", async () => {
    const wrong = { ...replyHit(2, 'Heron tea.'), citation: `house/strut:thread/plans/1@${'e'.repeat(12)}` };
    mount(base({ householdSearch: { q: 'heron', scope: 'everything', results: [wrong] }, householdRead: ((path: string) => houseDoc(path, 'Plans', A, { replies: [reply(1), reply(2)] })) as never }));
    openPicker();
    typeIn('heron');
    fireEvent.click(await option(/Plans · #2/));
    await waitFor(() => expect(screen.queryByText('Reading…')).toBeNull());
    expect(screen.queryByTestId('citation-preview')).toBeNull();
    expect((insertButton() as HTMLButtonElement).disabled).toBe(true);
  });

  it("195.8/q3: in her input with the filter on, the reply's thread and the reply are listed under Threads", async () => {
    mount(base({ householdSearch: { q: 'osprey', scope: 'everything', results: [replyHit(1, 'An osprey dove.')] }, householdRead: ((path: string) => houseDoc(path, 'Plans', A, { replies: [reply(1)] })) as never }), HER);
    openPicker();
    fireEvent.click(screen.getByRole('button', { name: 'This workspace' }));
    typeIn('osprey');
    fireEvent.click(screen.getByRole('button', { name: 'Threads' }));
    await option(/Plans · #1/);
    expect(screen.getAllByRole('option').map((o) => titleOf(o))).toEqual(['Plans', "Plans · #1 · Lily's witness"]);
  });
});
