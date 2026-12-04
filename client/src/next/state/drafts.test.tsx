import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { installApi } from '../../stories/mockApi';
import { ChatTab } from '../chat/ChatTab';
import { Composer } from '../house/Composer';
import { Mail } from '../inbox/Mail';
import { Editor } from '../records/Editor';
import { FileEdit } from '../soul/FileEdit';
import { NoteAction } from '../soul/NoteAction';
import { draftKey, useDraft, useDrafts } from './drafts';
import { SubjectContext, type Subject } from './resident';
import { startAt } from './testing';

// Andrew, 2026-12-04: "let's avoid losing input contents on navigation"
// (client#31). Each surface is typed in, taken away (as a navigation, a
// subject switch or the tab re-tapped takes it), and shown again.

const LILY: Subject = { id: 'r1', slug: 'lily', name: 'Lily' };

window.matchMedia ??= (query: string) =>
  ({ matches: false, media: query, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList;

function frame(children: ReactNode, subject: Subject = LILY) {
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return (
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={subject}>{children}</SubjectContext.Provider>
    </QueryClientProvider>
  );
}

const box = (label: string | RegExp) => screen.getByLabelText(label) as HTMLTextAreaElement;
const type = (label: string | RegExp, value: string) => fireEvent.change(box(label), { target: { value } });

beforeEach(() => installApi({}));
afterEach(cleanup);

describe('the drafts store', () => {
  function Field({ k, initial }: { k: string; initial?: string }) {
    const [v, set, clear] = useDraft(k, initial);
    return (
      <>
        <textarea aria-label="field" value={v} onChange={(e) => set(e.target.value)} />
        <button type="button" onClick={clear}>
          clear
        </button>
      </>
    );
  }

  it('keeps a draft by its key, in session storage, and forgets it once written back or cleared', () => {
    render(<Field k="a" />);
    type('field', 'words');
    expect(useDrafts.getState().drafts).toEqual({ a: 'words' });
    expect(JSON.parse(sessionStorage.getItem('oneiroi.drafts') ?? '{}')).toEqual({ a: 'words' });
    type('field', '');
    expect(useDrafts.getState().drafts).toEqual({});
    expect(sessionStorage.getItem('oneiroi.drafts')).toBeNull();
  });

  it('shows the initial text until something is drafted, keeps an emptied editor empty, and clears to the initial', () => {
    render(<Field k="b" initial="saved text" />);
    expect(box('field').value).toBe('saved text');
    type('field', '');
    expect(box('field').value).toBe('');
    expect(useDrafts.getState().drafts).toEqual({ b: '' });
    fireEvent.click(screen.getByRole('button', { name: 'clear' }));
    expect(box('field').value).toBe('saved text');
  });

  it('keeps two identities apart', () => {
    render(<Field k={draftKey('r1', 'chat')} />);
    type('field', 'to Lily');
    cleanup();
    render(<Field k={draftKey('r2', 'chat')} />);
    expect(box('field').value).toBe('');
  });
});

describe('each surface keeps its draft (client#31)', () => {
  it('the chat composer, across a remount and back from another resident', () => {
    startAt('#/r/lily/chat');
    render(frame(<ChatTab residentId="r1" residentName="Lily" path="" />));
    type('Message Lily', 'half a thought');
    cleanup();
    render(frame(<ChatTab residentId="r2" residentName="Wren" path="" />, { id: 'r2', slug: 'wren', name: 'Wren' }));
    expect(box('Message Wren').value).toBe('');
    cleanup();
    render(frame(<ChatTab residentId="r1" residentName="Lily" path="mail" />));
    cleanup();
    render(frame(<ChatTab residentId="r1" residentName="Lily" path="" />));
    expect(box('Message Lily').value).toBe('half a thought');
  });

  it('the thread composer, by its thread, until it is sent', async () => {
    const mount = (draft: string) => render(frame(<Composer label="Reply" wordsLabel="Your reply" placeholder="Reply" sendLabel="Send it" draft={draft} send={() => Promise.resolve()} />));
    mount(draftKey('house', 'thread', 'a'));
    type('Your reply', 'in thread a');
    cleanup();
    mount(draftKey('house', 'thread', 'b'));
    expect(box('Your reply').value).toBe('');
    cleanup();
    mount(draftKey('house', 'thread', 'a'));
    expect(box('Your reply').value).toBe('in thread a');
    fireEvent.click(screen.getByRole('button', { name: 'Send it' }));
    await waitFor(() => expect(box('Your reply').value).toBe(''));
    expect(useDrafts.getState().drafts).toEqual({});
  });

  it('a letter, its card opening on it again', async () => {
    installApi({ letterAddresses: ['Free time', 'house'], letters: [], correspondence: [], replies: [], blocks: [] } as never);
    render(frame(<Mail />));
    fireEvent.click(await screen.findByText('Write a letter'));
    type('Letter', 'Dear Lily');
    cleanup();
    render(frame(<Mail />));
    const letter = await screen.findByLabelText('Letter');
    expect((letter as HTMLTextAreaElement).value).toBe('Dear Lily');
    expect(letter.closest('details')?.open).toBe(true);
  });

  it('a record edit, over the file as saved, until it is discarded', async () => {
    installApi({ documentRead: { content: 'as saved' } as never, acquireLease: { path: 'a.md' } as never, releaseLease: undefined as never });
    const mount = () => render(frame(<Editor residentId="r1" path="notes/a.md" onDone={() => undefined} />));
    mount();
    await waitFor(() => expect(box('notes/a.md, as it will be').value).toBe('as saved'));
    type('notes/a.md, as it will be', 'as I would have it');
    type('A note on this change', 'tidied');
    cleanup();
    mount();
    await waitFor(() => expect(box('notes/a.md, as it will be').value).toBe('as I would have it'));
    expect(box('A note on this change').value).toBe('tidied');
    fireEvent.click(screen.getByRole('button', { name: 'Discard' }));
    expect(useDrafts.getState().drafts).toEqual({});
  });

  it('a proposed soul edit and its note', async () => {
    installApi({ files: [{ name: 'SOUL.md', content: 'her words' }] as never });
    const mount = () => render(frame(<FileEdit file="SOUL.md" onDone={() => undefined} />));
    mount();
    await waitFor(() => expect(box('SOUL.md, as you propose it').value).toBe('her words'));
    type('SOUL.md, as you propose it', 'her words, and mine');
    type('Note', 'why');
    cleanup();
    mount();
    await waitFor(() => expect(box('SOUL.md, as you propose it').value).toBe('her words, and mine'));
    expect(box('Note').value).toBe('why');
  });

  it('a consent note, open again on its draft, gone once cancelled', async () => {
    const mount = () => render(frame(<NoteAction label="Affirm" confirm="Affirm with this note" placeholder="why" run={() => Promise.resolve()} area={['soul', 'habits']} item={3} />));
    mount();
    fireEvent.click(screen.getByRole('button', { name: 'Affirm' }));
    type('Note: Affirm', 'kept it all week');
    cleanup();
    mount();
    expect(box('Note: Affirm').value).toBe('kept it all week');
    fireEvent.click(screen.getByRole('button', { name: 'Cancel' }));
    expect(useDrafts.getState().drafts).toEqual({});
    await act(() => Promise.resolve());
  });
});
