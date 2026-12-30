import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import { CiteScopeContext } from '../shell/picker/scope';
import { Nouns } from './Nouns';

// 195.9/q1 (client#47): "+" on his prose on a goal or project, never on a domain's value.
// React Aria reads meta tags via CSS.escape, missing from jsdom.
globalThis.CSS ??= { escape: (s: string) => s } as unknown as typeof CSS;
// jsdom has no matchMedia; the picker asks it whether the screen is wide.
const media = window.matchMedia;
beforeEach(() => { window.matchMedia = ((q: string) => ({ matches: q !== '(pointer: coarse)', media: q, onchange: null, addListener: () => {}, removeListener: () => {}, addEventListener: () => {}, removeEventListener: () => {}, dispatchEvent: () => false })) as typeof window.matchMedia; });
afterEach(() => { cleanup(); vi.restoreAllMocks(); window.matchMedia = media; });

const SRV = 'oneiroi.example';
const part = (id: string, p: string, text: string) => ({ id, op: 'state', actor: 'account:a', recorded: '2026-12-02', part: p, text, statement: id, labels: [{ domain: 'common_room' }] });
const doc = { noun: 'noun/9', name: 'Harbor', sides: ['noun/9'], kind: 'project', retired: false, full: true, aliases: [], summary: null, history_label: 'h', history: [], backlinks: [], observations: [],
  statement: [part('statement/1', 'what', 'A harbor for the boat.')],
  candidates: [{ id: 'candidate/1', op: 'candidate', actor: 'resident:r', recorded: '2026-12-02', text: 'I owe my brother.', state: 'live', label: 'Quoted', source: 'transcript/s/t', labels: [] }] };
const framing = { id: 'framing/1', op: 'framing', actor: 'account:a', recorded: '2026-12-02', text: 'Family first.', statement: 'framing/1', state: 'current', labels: [{ domain: 'common_room' }] };
const nouns = { documents: [doc], proposals: [], goals: { cut_over: true, migrated: null, list: [{ framing: 'framing/1' }], framing: [framing] } };
const letterCite = `lily@${SRV}:letter/3`;

function page(target = '') {
  vi.spyOn(api, 'nouns').mockResolvedValue(nouns as never);
  vi.spyOn(api, 'agreement').mockResolvedValue({ persons: { witness: 'account:a', resident: 'resident:r' }, domains: [] } as never);
  vi.spyOn(api, 'me').mockResolvedValue({ account_id: 'a1', email: 'w@x', residents: ['r'], server: SRV } as never);
  vi.spyOn(api, 'residents').mockResolvedValue([{ id: 'r', slug: 'lily', name: 'Lily' }] as never);
  vi.spyOn(api, 'search').mockImplementation(((_id: string, q: string, scope: string) => Promise.resolve({ q, scope, results: scope === 'letters' ? [{ type: 'letter', ref: { number: 3 }, title: '#3 · Lily → Andrew', snippet: 'Dear you', at: '2026-12-01T10:00:00Z', score: null }] : [] })) as never);
  vi.spyOn(api, 'citationFollow').mockImplementation(((_id: string, c: string) => Promise.resolve({ citation: c, content: '#3 from Lily, to Andrew, 2026-12-01 10:00 UTC:\nDear you', label: 'letter #3 (lily) from Lily, to Andrew, 2026-12-01 10:00 UTC', notices: [], opens: { act: null, commit: null, key: null, kind: 'letter', number: 3, path: null, question: null, ref: null, reply: null, respell: null, scope: 'lily', section: null, session: null, turn: null }, reason: null, resolved: true, words: null })) as never);
  const write = vi.spyOn(api, 'nounStatement').mockResolvedValue({ rows: [] } as never);
  render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } })}>
    <CiteScopeContext.Provider value={{ kind: 'resident', who: { id: 'r', slug: 'lily', name: 'Lily' } }}>
      <Nouns residentId="r" target={target} onOpen={vi.fn()} onBack={vi.fn()} />
    </CiteScopeContext.Provider>
  </QueryClientProvider>);
  return write;
}
// The "+" beside a box: WithCite puts it next to the box's own wrapper.
const plusBeside = (box: HTMLElement) => Array.from(box.parentElement!.parentElement!.children).find((c) => c.matches('button[aria-label="Add a citation"]')) ?? null;
const box = (label: string, i = 0) => screen.getAllByLabelText(label).filter((e) => e.tagName === 'TEXTAREA')[i] as HTMLTextAreaElement;

it('shows "+" on each of his six prose inputs and on neither "Set its domain"', async () => {
  page('noun/9');
  // On the goal's page: Change and Write this part on his statement, Rewrite on a candidate.
  fireEvent.click(await screen.findByText('Write this part'));
  expect(plusBeside(box('Write this part'))).not.toBeNull();
  fireEvent.click(screen.getAllByText('Change')[0]);
  expect(plusBeside(box('Change'))).not.toBeNull();
  fireEvent.click(screen.getByText('Rewrite'));
  expect(plusBeside(box('Rewrite'))).not.toBeNull();
  fireEvent.click(screen.getAllByText('Set its domain')[0]);
  expect(plusBeside(box('Set its domain'))).toBeNull();
  cleanup();
  // On the list: Write framing, Change on framing, Start's words; framing's domain has none.
  page();
  fireEvent.click(await screen.findByText('Write framing'));
  expect(plusBeside(box('Write framing'))).not.toBeNull();
  fireEvent.click(screen.getByText('Change'));
  expect(plusBeside(box('Change'))).not.toBeNull();
  fireEvent.click(screen.getByText('Set its domain'));
  expect(plusBeside(box('Set its domain'))).toBeNull();
  fireEvent.click(screen.getByText('Start a goal or project'));
  expect(plusBeside(box('Its words'))).not.toBeNull();
  // The name is a single line: no "+".
  expect(plusBeside(screen.getByLabelText('Name'))).toBeNull();
});

it('inserts the previewed string without saving, and Save then sends it with the citation', async () => {
  const write = page();
  fireEvent.click(await screen.findByText('Write framing'));
  const words = box('Write framing');
  fireEvent.change(words, { target: { value: 'Family first, see ' } });
  words.setSelectionRange(words.value.length, words.value.length);
  const plus = plusBeside(words) as HTMLElement;
  fireEvent.pointerDown(plus);
  fireEvent.click(plus);
  fireEvent.change(screen.getByRole('combobox', { name: 'Search for a citation' }), { target: { value: 'dear' } });
  fireEvent.click(await screen.findByRole('option', { name: /#3 · Lily → Andrew/ }));
  expect((await screen.findByTestId('citation-preview')).textContent).toContain(letterCite);
  fireEvent.click(screen.getByRole('button', { name: 'Insert' }));
  await waitFor(() => expect(box('Write framing').value).toBe(`Family first, see ${letterCite}`));
  expect(write).not.toHaveBeenCalled();
  fireEvent.click(screen.getByText('Save'));
  await waitFor(() => expect(write).toHaveBeenCalledTimes(1));
  expect(JSON.stringify(write.mock.calls[0])).toContain(`Family first, see ${letterCite}`);
});
