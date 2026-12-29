import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { useDrafts } from '../state/drafts';
import { installApi } from '../../stories/mockApi';
import { RecordsTab } from '../records/RecordsTab';
import { library, read } from '../records/storyData';
import { SubjectContext } from '../state/resident';
import { startAt } from '../state/testing';
import { ChatTab } from './ChatTab';
import { chatApi, letter, messages, session } from './storyData';

const CHAT = '#/r/lily/chat';
const OWN_DOC = '#/r/lily/records/doc/design/rivers.md';

window.matchMedia ??= (media: string) =>
  ({ matches: true, media, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList;

function Frame({ children }: { children: ReactNode }) {
  return (
    <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
      <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>{children}</SubjectContext.Provider>
    </QueryClientProvider>
  );
}

function mountChat(path = '') {
  startAt(path ? `${CHAT}/${path}` : CHAT);
  const links = [
    'lily:design/rivers.md',
    'house/strut:doc/plans/week.md',
    'house/strut:task/55',
    'house/strut:step/55.12',
    'house/strut:question/54.8/q1',
    'scarlett:design/x.md',
    'house/strut:doc/shared/lily/design/x.md',
    'house/strut:step/66',
    'succession/lily-7:step/3.2',
  ];
  installApi(chatApi({
    library: { ...library, kinds: [...library.kinds, { kind: 'design', label: 'Design', position: 4 }] },
    document: read('From the peek, see house/strut:task/2.', { path: 'design/rivers.md' }),
    letters: [letter(1, null, 'own', 'From the run, see lily:design/rivers.md@abc1234 and house/strut:step/55.12.', { from: 'Work · #55', use_citations: ['house/strut:task/19'] })],
    transcriptPage: {
      session,
      drew_on: {},
      more: false,
      messages: [
        { ...messages[2], content: links.join(', '), use_citations: ['lily:bookmark/17'] },
        { ...messages[5], content: 'You were woken in the Oneiroi chat because letters came for you here: #1 from Work.' },
      ],
    },
  }));
  return render(<ChatTab residentId="r1" residentName="Lily" path={path} />, { wrapper: Frame });
}

const link = (name: string, scope: Pick<typeof screen, 'getByRole'> = screen) => scope.getByRole('link', { name });


afterEach(() => {
  cleanup();
  startAt('#/');
});

describe("client#37's chat case", () => {
  it('routes each citation by its scope, including a letter from a Work run', async () => {
    const { container } = mountChat();
    await screen.findByRole('link', { name: 'design/rivers.md' });
    const conversation = within(screen.getByRole('region', { name: 'Conversation with Lily' }));
    const message = within(conversation.getByRole('link', { name: 'design/rivers.md' }).closest('p')!);
    const address = (name: string) => link(name, message).getAttribute('href');
    expect(address('design/rivers.md')).toBe(OWN_DOC);
    const chip = conversation.getByRole('button', { name: 'bookmark/17' });
    expect(within(chip.parentElement!).getByText('Citations you can see')).toBeTruthy();
    expect(address('house/strut:doc/plans/week.md')).toBe('#/house/records/doc/plans/week.md');
    expect(address('house/strut:task/55')).toBe('#/work/task/55');
    expect(address('house/strut:step/55.12')).toBe('#/work/task/55/act/55.12');
    expect(address('house/strut:question/54.8/q1')).toBe('#/work/task/54/act/54.8');
    expect(address('scarlett:design/x.md')).toBe('#/r/scarlett/records/doc/design/x.md');
    expect(address('house/strut:doc/shared/lily/design/x.md')).toBe('#/house/records/doc/shared/lily/design/x.md');
    expect(screen.getByText('house/strut:step/66').tagName).toBe('SPAN');
    expect(screen.getByText('succession/lily-7:step/3.2').tagName).toBe('SPAN');
    const card = within(await screen.findByRole('article', { name: 'Mail thread #1' }));
    fireEvent.click(card.getByText(/^From the run/, { selector: 'summary' }));
    expect(link('design/rivers.md@abc1234', card).getAttribute('href')).toBe(OWN_DOC);
    expect(link('house/strut:step/55.12', card).getAttribute('href')).toBe('#/work/task/55/act/55.12');
    expect(card.getByText('Citations you can see')).toBeTruthy();
    expect(link('house/strut:task/19', card).getAttribute('href')).toBe('#/work/task/19');
    expect(container.querySelector('a[href^="#/work/doc/"]')).toBeNull();

    fireEvent.click(link('design/rivers.md'));
    const peek = screen.getByLabelText('Peek: design/rivers.md');
    expect(window.location.hash).toBe(CHAT);
    const nested = await within(peek).findByRole('link', { name: 'house/strut:task/2' });
    expect(nested.getAttribute('href')).toBe('#/work/task/2');
    fireEvent.click(within(peek).getByRole('button', { name: 'Open in Records' }));
    expect(window.location.hash).toBe(OWN_DOC);
  });

  it('follows a house task link in the peek', async () => {
    mountChat();
    fireEvent.click(await screen.findByRole('link', { name: 'design/rivers.md' }));
    fireEvent.click(await within(screen.getByLabelText('Peek: design/rivers.md')).findByRole('link', { name: 'house/strut:task/2' }));
    await waitFor(() => expect(window.location.hash).toBe('#/work/task/2'));
    expect(screen.queryByLabelText(/Peek: task/)).toBeNull();
  });

  it('a plain click on a house task follows its Work address without opening a peek', async () => {
    mountChat();
    fireEvent.click(await screen.findByRole('link', { name: 'house/strut:task/55' }));
    await waitFor(() => expect(window.location.hash).toBe('#/work/task/55'));
    expect(screen.queryByLabelText(/^Peek:/)).toBeNull();
  });

  it('opens an own document peek from a letter in Mail', async () => {
    mountChat('mail');
    const card = within(await screen.findByRole('region', { name: 'Letters' }));
    fireEvent.click(card.getByRole('button', { name: /^All/ }));
    fireEvent.click(await card.findByText(/^From the run/, { selector: 'summary' }));
    fireEvent.click(link('design/rivers.md@abc1234', card));
    expect(screen.getByLabelText('Peek: design/rivers.md')).toBeTruthy();
    expect(window.location.hash).toBe(`${CHAT}/mail`);
  });

  it('opens a document from the Records peek at the same address as its chat chip', () => {
    startAt('#/r/lily/records/cite/design/rivers.md');
    installApi({ library, document: read('Rivers.', { path: 'design/rivers.md' }) });
    render(<RecordsTab residentId="r1" path="cite/design/rivers.md" />, { wrapper: Frame });
    fireEvent.click(screen.getByRole('button', { name: 'Open in Records' }));
    expect(window.location.hash).toBe(OWN_DOC);
  });
});


// screen:next-shell's example 26 (client#47): the picker in her chat.
describe("the citation picker in her chat's message box", () => {
  it("example 26: Chat's keys and draft — closed, Enter sends and Shift-Enter breaks the line; an inserted letter's citation is drafted once, kept for a reload, and not sent until Enter", async () => {
    globalThis.CSS ??= { escape: (s: string) => s } as unknown as typeof CSS;
    const before = window.matchMedia;
    window.matchMedia = ((media: string) => ({ ...before(media), matches: media !== '(pointer: coarse)' })) as typeof window.matchMedia;
    try {
      startAt(CHAT);
      const SRV = 'oneiroi.example';
      installApi(
        chatApi({
          me: { account_id: 'a1', email: 'w@x', residents: ['r1'], server: SRV },
          residents: [{ id: 'r1', slug: 'lily', name: 'Lily' }] as never,
          householdShelf: { slug: 'strut', contract: '', total: 0, from: 0, next: null, threads: [], documents: [] } as never,
          // As the server answers: her letters only from the letters scope; a letter's follow its head line, then its words.
          search: ((_id: string, q: string, scope: string) => ({ q, scope, results: scope === 'letters' ? [{ type: 'letter', ref: { number: 3 }, title: '#3 · Lily → Andrew', snippet: 'Dear you', at: '2026-12-01T10:00:00Z', score: null }] : [] })) as never,
          citationFollow: ((_id: string, c: string) => ({ citation: c, content: '#3 from Lily, to Andrew, 2026-12-01 10:00 UTC:\nDear you', label: 'letter #3 (lily) from Lily, to Andrew, 2026-12-01 10:00 UTC', notices: [], opens: { act: null, commit: null, key: null, kind: 'letter', number: 3, path: null, question: null, ref: null, reply: null, respell: null, scope: 'lily', section: null, session: null, turn: null }, reason: null, resolved: true, words: null })) as never,
        }),
      );
      render(<ChatTab residentId="r1" residentName="Lily" path="" />, { wrapper: Frame });
      const box = (await screen.findByRole('textbox', { name: 'Message Lily' })) as HTMLTextAreaElement;
      const drafted = () => useDrafts.getState().drafts['r1|chat'];
      const puts = vi.spyOn(useDrafts.getState(), 'put');
      fireEvent.change(box, { target: { value: 'see' } });
      const shift = fireEvent.keyDown(box, { key: 'Enter', shiftKey: true });
      expect(shift).toBe(true);
      expect(drafted()).toBe('see');
      puts.mockClear();
      const plus = screen.getByRole('button', { name: 'Add a citation' });
      fireEvent.pointerDown(plus);
      fireEvent.click(plus);
      fireEvent.change(screen.getByRole('combobox', { name: 'Search for a citation' }), { target: { value: 'dear' } });
      fireEvent.click(await screen.findByRole('option', { name: /#3 · Lily → Andrew/ }));
      await screen.findByTestId('citation-preview');
      fireEvent.click(screen.getByRole('button', { name: 'Insert' }));
      expect(puts).toHaveBeenCalledTimes(1);
      expect(drafted()).toBe(`see lily@${SRV}:letter/3`);
      expect(sessionStorage.getItem('oneiroi.drafts')).toContain(`see lily@${SRV}:letter/3`);
      await waitFor(() => expect(document.activeElement).toBe(box));
      fireEvent.keyDown(box, { key: 'Enter' });
      expect(drafted()).toBeUndefined();
    } finally {
      window.matchMedia = before;
    }
  });
});
