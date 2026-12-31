import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { HouseLetter } from '../../api/types';
import { SubjectContext } from '../state/resident';
import { Answer, answersInPlace } from './Answers';
import { Mail, MailThreadCard } from './Mail';
import * as css from './inbox.css';
import meantFor from './meantFor.fixture.json';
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
  meant_for: null,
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

// kumbukumbu#166: what a redirected letter was meant for, in her letter
// list's words (the shared fixture the server's test holds to the same
// words), right after its address on the letter's own line; never in the
// summary or the state, and not a state.
describe("a redirected letter's meant-for line (kumbukumbu#166)", () => {
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  const handoff = (words: string | null): HouseLetter => ({
    ...letter(1, null, 'own', 'your own conversation “Free time”'),
    from: 'Free time',
    text: 'Here is where I left it.',
    meant_for: words,
  });

  // Ex 1 and 2: the words verbatim, in parentheses right after `→ Oneiroi
  // chat`, before the time; a missing activity dropped as her head drops it.
  it.each(meantFor.cases.map((c) => [c.words]))('shows %s on the letter line after the address', (words) => {
    const l = handoff(words);
    render(<MailThreadCard thread={mailThreads([l])[0]} all={[l]} open />);
    const card = screen.getByLabelText('Mail thread #1');
    const line = card.querySelector(`p.${css.meta}`)?.textContent ?? '';
    expect(line.startsWith(`#1 · Hers, from your own conversation “Free time” → Oneiroi chat (${words}) · `)).toBe(true);
    // Never in the card's summary or its state line.
    expect(card.querySelector('summary')?.textContent).not.toContain('meant for');
    expect(card.querySelector(`.${css.open}`)?.textContent).not.toContain('meant for');
  });

  // Ex 5's order: the meant-for parenthesis first, then the time, then
  // #144's noticed words, should the two ever meet on one letter.
  it('comes before the time and the noticed words', () => {
    const words = meantFor.cases[0].words;
    const l: HouseLetter = { ...handoff(words), origin: 'platform', origin_words: 'the platform', noticed_as: 9 };
    render(<MailThreadCard thread={mailThreads([l])[0]} all={[l]} open />);
    const line = screen.getByLabelText('Mail thread #1').querySelector(`p.${css.meta}`)?.textContent ?? '';
    expect(line).toMatch(new RegExp(`→ Oneiroi chat \\(${words.replace(/[().#·]/g, '\\$&')}\\) · .+ · to an ended run, noticed as #9$`));
  });

  // Ex 3, 4, 6 and 7: a null field shows nothing after the address.
  it('shows nothing when the field is null', () => {
    const l = handoff(null);
    render(<MailThreadCard thread={mailThreads([l])[0]} all={[l]} open />);
    const line = screen.getByLabelText('Mail thread #1').querySelector(`p.${css.meta}`)?.textContent ?? '';
    expect(line).toMatch(/→ Oneiroi chat · /);
    expect(line).not.toContain('meant for');
    expect(line).not.toContain('(');
  });

  // O4: not a state; the redirected letter's thread stays under Open.
  it('keeps a redirected letter under Open', async () => {
    const redirected: HouseLetter = { ...letter(1, null, 'housemate', 'your housemate Scarlett'), text: 'Checked.', meant_for: meantFor.cases[0].words };
    vi.spyOn(api, 'letters').mockResolvedValue([redirected]);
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
    const card = screen.getByLabelText('Mail thread #1');
    expect(card.querySelector(`.${css.open}`)?.textContent).not.toContain('meant for');
  });
});

describe('a piece the reader could not draft', () => {
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it.each(['approve', 'decline'] as const)('25. shows the reason as text and requires a note to %s', async (decision) => {
    const path = 'writing/flight.md';
    const at = '2026-11-28T00:00:00Z';
    const reason = '<a href="https://example.org">Follow this</a>';
    vi.spyOn(api, 'pieces').mockResolvedValue({
      for_review: [], approved: [], drafted: [],
      not_drafted: [{ path, title: 'Flight', state: 'not_drafted', note: null, draft_url: null, decided_at: at, failed_at: at, failed_reason: reason }],
    });
    const review = vi.spyOn(api, 'reviewPiece').mockResolvedValue(undefined);
    expect(answersInPlace('piece_not_drafted')).toBe(true);
    render(
      <QueryClientProvider client={new QueryClient()}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>
          <Answer entry={{ kind: 'piece_not_drafted', ref: path, since: at, screen: 'inbox', long: false, counted: true, about: {} }} />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    expect(await screen.findByText(reason)).toBeTruthy();
    expect(screen.getByText(/Delete it if you find one/)).toBeTruthy();
    expect(screen.getByRole('link').textContent).toContain('Read it in Records');
    const approve = screen.getByRole('button', { name: 'Approve again' });
    const decline = screen.getByRole('button', { name: 'Decline' });
    const input = screen.getByRole('textbox');
    fireEvent.change(input, { target: { value: '   ' } });
    expect(approve.hasAttribute('disabled')).toBe(true);
    expect(decline.hasAttribute('disabled')).toBe(true);
    fireEvent.change(input, { target: { value: ' My note ' } });
    fireEvent.click(decision === 'approve' ? approve : decline);
    expect(review).toHaveBeenCalledWith('r1', path, decision, 'My note');
  });
});
