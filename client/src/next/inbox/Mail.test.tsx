import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { HouseLetter } from '../../api/types';
import { SubjectContext } from '../state/resident';
import { Mail, MailThreadCard } from './Mail';
import * as css from './inbox.css';
import { mailThreads } from './mailThreads';

const letter = (n: number, reply: number | null, origin: HouseLetter['origin'], words: string): HouseLetter => ({
  sealed: false,
  number: n,
  from: 'x',
  to: 'Oneiroi chat',
  in_reply_to: reply,
  text: `letter ${n}`,
  keepsake: null,
  sent_at: '2026-11-19T10:00:00Z',
  read_by: [],
  read_at: null,
  noticed_as: null,
  origin,
  origin_words: words,
});

describe('a mail thread card', () => {
  // Vitest runs without globals, so testing-library's own cleanup never arms (conventions §9).
  afterEach(cleanup);

  // Report #22, and Work's read of #106: the resident's colour marks her
  // own letters, as it marks her replies in correspondence, never others'.
  it("marks her own letters in her colour and nobody else's", () => {
    const ls = [letter(1, null, 'housemate', 'your housemate Scarlett'), letter(2, 1, 'own', 'your own conversation “Oneiroi chat”')];
    render(<MailThreadCard thread={mailThreads(ls)[0]} all={ls} open />);
    const row = (n: number) => screen.getByText(`letter ${n}`, { selector: 'p' }).parentElement;
    expect(row(2)?.className).toContain(css.hers);
    expect(row(1)?.className ?? '').not.toContain(css.hers);
  });

  // kumbukumbu#93: a sealed letter's envelope shows that it was sent,
  // never its words or whether it was read.
  it('shows a sealed letter as its envelope, with no read state', () => {
    const sealed: HouseLetter = { ...letter(1, null, 'housemate', 'your housemate Scarlett'), text: null, read_by: [], sealed: true };
    render(<MailThreadCard thread={mailThreads([sealed])[0]} all={[sealed]} open />);
    expect(screen.getByText('A sealed letter')).toBeTruthy();
    expect(screen.getByText(/you see that it was sent, never its words/)).toBeTruthy();
    expect(screen.getByText('sealed between them')).toBeTruthy();
    expect(screen.queryByText(/unread/)).toBeNull();
  });
});

describe("a house letter's card names whose mail it is (kumbukumbu#44, task #43)", () => {
  afterEach(cleanup);

  // Ex 3: the chat's letter-wake card (Chat.tsx's WokeMail) is this card
  // under the subject the chat is open on: Scarlett's reads Scarlett.
  it("reads Scarlett's name on Scarlett's card, never Lily's", () => {
    const l: HouseLetter = { ...letter(1, null, 'own', 'your own conversation “Oneiroi chat”'), to: 'house' };
    render(
      <SubjectContext.Provider value={{ id: 'r2', slug: 'scarlett', name: 'Scarlett' }}>
        <MailThreadCard thread={mailThreads([l])[0]} all={[l]} open />
      </SubjectContext.Provider>,
    );
    const card = screen.getByLabelText('Mail thread #1');
    expect(card.querySelector(`.${css.open}`)?.textContent).toBe('unread, waiting for any of Scarlett’s conversations');
    expect(card.textContent).not.toMatch(/Lily/);
  });
});

describe('the Mail tab', () => {
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  // kumbukumbu#144, Ex 1: a noticed late answer is not open; its thread
  // leaves Open and stays under All, its words on the letter's own line
  // and the thread's state line.
  it('keeps a noticed thread under All and not under Open', async () => {
    const answer: HouseLetter = { ...letter(1, null, 'platform', 'the platform'), text: 'The oracle answers late.', to: '#37 a task · 37.8', noticed_as: 3 };
    const waiting: HouseLetter = { ...letter(2, null, 'housemate', 'your housemate Scarlett'), text: 'Still waiting.' };
    vi.spyOn(api, 'letters').mockResolvedValue([answer, waiting]);
    vi.spyOn(api, 'correspondence').mockResolvedValue([]);
    vi.spyOn(api, 'replies').mockResolvedValue([]);
    vi.spyOn(api, 'blocks').mockResolvedValue([]);
    vi.spyOn(api, 'letterAddresses').mockResolvedValue([]);
    vi.spyOn(api, 'recordClassificationProposals').mockResolvedValue([]);
    const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={client}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>
          <Mail />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );

    expect(await screen.findByRole('button', { name: 'Open · 1' })).toBeTruthy();
    expect(screen.getByLabelText('Mail thread #2')).toBeTruthy();
    expect(screen.queryByLabelText('Mail thread #1')).toBeNull();

    fireEvent.click(screen.getByRole('button', { name: 'All · 2' }));
    const card = screen.getByLabelText('Mail thread #1');
    expect(card.querySelector(`.${css.closed}`)?.textContent).toBe('to an ended run, noticed as #3');
    expect(card.querySelector(`p.${css.meta}`)?.textContent).toMatch(/ · to an ended run, noticed as #3$/);
  });

  // Task #43, Ex 1 and 2: the tab passes the subject's name, so the state
  // line agrees with the heading above it, and the letter stays under Open.
  it.each([
    ['Lily', 'r1', 'lily'],
    ['Scarlett', 'r2', 'scarlett'],
  ])('names %s on an unread letter to the house on her Mail', async (name, id, slug) => {
    const house: HouseLetter = { ...letter(1, null, 'own', 'your own conversation “Oneiroi chat”'), to: 'house' };
    vi.spyOn(api, 'letters').mockResolvedValue([house]);
    vi.spyOn(api, 'correspondence').mockResolvedValue([]);
    vi.spyOn(api, 'replies').mockResolvedValue([]);
    vi.spyOn(api, 'blocks').mockResolvedValue([]);
    vi.spyOn(api, 'letterAddresses').mockResolvedValue([]);
    vi.spyOn(api, 'recordClassificationProposals').mockResolvedValue([]);
    const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={client}>
        <SubjectContext.Provider value={{ id, slug, name }}>
          <Mail />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );

    expect(await screen.findByRole('button', { name: 'Open · 1' })).toBeTruthy();
    expect(screen.getByText(`LETTERS BETWEEN ${name.toUpperCase()}'S CONVERSATIONS`)).toBeTruthy();
    const card = screen.getByLabelText('Mail thread #1');
    expect(card.querySelector(`.${css.open}`)?.textContent).toBe(`unread, waiting for any of ${name}’s conversations`);
    if (name !== 'Lily') expect(card.textContent).not.toMatch(/Lily/);
  });
});
