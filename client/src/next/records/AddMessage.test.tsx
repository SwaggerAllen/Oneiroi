import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api, RequestFailed, RequestTimedOut } from '../../api/client';
import type { LibraryDocument, LibraryIndex, PasteAnswer } from '../../api/types';
import { SubjectContext } from '../state/resident';
import { AddMessage } from './AddMessage';
import { useDrafts } from "../state/drafts";
import { Conversation } from "./Conversation";
import { batchCount, nowWritten } from "./message";

const doc = (d: Partial<LibraryDocument>): LibraryDocument => ({
  path: 'human-correspondence/sam.md',
  kind: 'human-correspondence',
  title: 'Sam and the lease',
  status: null,
  bytes: 10,
  versions: 1,
  written_at: null,
  created_at: null,
  written_by: 'witness',
  missing_at: null,
  note: null,
  ...d,
});

const shelf = (kinds: string[], documents: LibraryDocument[]): LibraryIndex => ({
  kinds: kinds.map((kind, position) => ({ kind, label: kind, position })),
  documents,
  unadopted: [],
});

function wrap(children: ReactNode) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return (
    <QueryClientProvider client={client}>
      <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>{children}</SubjectContext.Provider>
    </QueryClientProvider>
  );
}

const path = 'human-correspondence/conversation-with-sam.md';
const written = '2026-12-14T09:05:00-08:00';
const section = { id: '880e0baa-acde-5ab9-ae9b-35d95e98472d', from: 'Sam', written, added: '2026-12-15T20:00:00+00:00' };
const done: PasteAnswer = { path, kind: 'human-correspondence', created: true, changed: true, indexed: true, section, placement: { at: 'end' } };
const failed = (kind: string, details?: unknown, site?: string) =>
  new RequestFailed(site ? 422 : 409, { kind, site, details, meaning: 'Refused', request_id: 'r' });
const duplicate = failed('seshat_paste_duplicate', { earlier: { from: 'Sam', written, path } });
const field = (name: string) => screen.getByLabelText<HTMLInputElement>(name);
const change = (name: string, value: string) => fireEvent.change(field(name), { target: { value } });
const click = (name = 'Add') => fireEvent.click(screen.getByRole('button', { name }));
const success = () => screen.findByText(/^Added /);

function pendingAnswer() {
  let resolve!: (result: PasteAnswer) => void;
  const promise = new Promise<PasteAnswer>((done) => { resolve = done; });
  return { promise, resolve };
}

function open() {
  vi.spyOn(api, 'me').mockResolvedValue({ name: 'Andrew', email: 'andrew@example.com', residents: ['r1'] });
  vi.spyOn(api, 'document').mockResolvedValue({ content: '# Sam and the lease\n\nWith Sam.\n' });
  render(wrap(<AddMessage residentId="r1" onCite={() => undefined} onBack={() => undefined} />));
}

async function draft(existing = false) {
  vi.spyOn(api, 'library').mockResolvedValue(shelf(['human-correspondence'], [doc({ path }), doc({ path: 'human/mine.md', kind: 'human', title: 'Mine' })]));
  const paste = vi.spyOn(api, 'paste').mockResolvedValue(done);
  open();
  await screen.findByRole('option', { name: 'Sam and the lease' });
  expect(screen.queryByRole('option', { name: 'Mine' })).toBeNull();
  if (existing) {
    change('Conversation', path);
    await screen.findByRole('heading', { name: 'Sam and the lease' });
  } else {
    change('With whom', 'Sam');
  }
  change('From', 'Sam');
  change('Written', '2026-12-14T09:05-08:00');
  change('Message', 'Signed.');
  return paste;
}

afterEach(() => {
  cleanup();
  useDrafts.setState({ drafts: {} });
  vi.restoreAllMocks();
});

describe('Records › Add a message (seshat/library#34)', () => {
  it('keeps Add disabled until the kind exists', async () => {
    vi.spyOn(api, 'library').mockResolvedValue(shelf(['human'], []));
    open();
    await screen.findByText(/Mira has no human-correspondence folder yet/);
    change('With whom', 'Sam');
    change('Message', 'Hi.');
    change('From', 'Sam');
    expect(screen.getByRole<HTMLButtonElement>('button', { name: 'Add' }).disabled).toBe(true);
  });

  it('15 confirms the kept copy, clearing only on success', async () => {
    const paste = await draft(true);
    change('Written', '2026-12-14T11:00-08:00');
    const pending = pendingAnswer();
    paste.mockRejectedValueOnce(duplicate).mockReturnValueOnce(pending.promise);
    click();
    expect((await screen.findByRole('alert')).textContent).toBe('Already in this conversation (Sam, 2026-12-14 09:05 -08:00). Add anyway?');
    click('Add anyway');
    expect(paste.mock.calls[1][1]).toEqual({ ...paste.mock.calls[0][1], confirm_duplicate: true });
    expect(field('Message').value).toBe('Signed.');
    pending.resolve(done);
    await success();
    expect(field('Message').value).toBe('');
  });

  it('16 editing dismisses confirmation and starts a new submission', async () => {
    const paste = await draft(true);
    paste.mockRejectedValueOnce(duplicate);
    click();
    await screen.findByRole('alert');
    change('Message', 'Signed, again.');
    expect(screen.queryByRole('alert')).toBeNull();
    click();
    await success();
    const second = paste.mock.calls[1][1];
    expect(second.submission).not.toBe(paste.mock.calls[0][1].submission);
    expect(second.confirm_duplicate).toBeUndefined();
    expect(second.text).toBe('Signed, again.');
  });

  it('20, 28 busy keeps the draft and the next Add reuses the submission', async () => {
    const paste = await draft(true);
    paste.mockRejectedValueOnce(failed('seshat_paste_busy'));
    click();
    const alert = await screen.findByRole('alert');
    expect(document.activeElement).toBe(alert);
    expect(alert.textContent).toBe('This conversation changed while adding. Nothing was written. Try again.');
    expect(field('Message').value).toBe('Signed.');
    click();
    await success();
    expect(paste.mock.calls[1]).toEqual(paste.mock.calls[0]);
  });

  it('21 taken switches to the offered path with the same submission', async () => {
    const paste = await draft();
    paste.mockRejectedValueOnce(failed('seshat_paste_invalid', { path }, 'seshat_pastes_taken'));
    click();
    expect((await screen.findByRole('alert')).textContent).toBe(`A conversation at ${path} already exists. Add this message to it?`);
    click('Add to it');
    await success();
    const first = paste.mock.calls[0][1];
    expect(first.with).toBe('Sam');
    expect(paste.mock.calls[1][1]).toEqual({ path, from: first.from, written_at: first.written_at, link: first.link, text: first.text, submission: first.submission });
    expect(field('Conversation').value).toBe(path);
  });

  it('23 warns, permits one whole message and warns again after adding', async () => {
    const paste = await draft();
    const text = 'Sam: hi\nAndrew: hey\nSam: so…';
    change('Message', text);
    const warning = 'This looks like several messages (about 3). Add the first one, then the next.';
    expect(screen.getByText(warning)).toBeTruthy();
    expect(screen.getByRole<HTMLButtonElement>('button', { name: 'Add' }).disabled).toBe(false);
    click("It's really one");
    expect(screen.queryByText(warning)).toBeNull();
    click();
    await success();
    expect(paste).toHaveBeenCalledExactlyOnceWith('r1', expect.objectContaining({ text, with: 'Sam' }));
    change('Message', text);
    expect(screen.getByText(warning)).toBeTruthy();
  });

  it('24 a 4,000-character letter gives no warning', async () => {
    await draft();
    change('Message', 'Dear Sam, '.repeat(400));
    expect(screen.queryByText(/several messages/)).toBeNull();
    expect(batchCount('Sam: hi\nSam: hello')).toBe(0);
    expect(batchCount('On Friday Sam wrote:\nHello\nReply')).toBe(2);
    expect(batchCount('2026-12-14T09:05-08:00\n12/14/26, 09:20')).toBe(2);
  });

  it('25 blocks a second shortcut while in flight', async () => {
    const paste = await draft();
    const pending = pendingAnswer();
    paste.mockReturnValueOnce(pending.promise);
    fireEvent.keyDown(field('Message'), { key: 'Enter', ctrlKey: true });
    fireEvent.keyDown(field('Written'), { key: 'Enter', metaKey: true });
    const button = screen.getByRole<HTMLButtonElement>('button', { name: 'Adding…' });
    expect(button.disabled).toBe(true);
    expect(button.getAttribute('aria-busy')).toBe('true');
    expect(paste).toHaveBeenCalledTimes(1);
    pending.resolve(done);
    await success();
  });

  it('26 loops with the other party, time, focus and placement announcement', async () => {
    vi.spyOn(api, 'library').mockResolvedValue(shelf(['human-correspondence'], []));
    const paste = vi.spyOn(api, 'paste').mockResolvedValue(done);
    open();
    expect(field('Written').value).toBe(nowWritten());
    expect(field('From').value).toBe('');
    change('With whom', 'Sam');
    change('From', 'Sam');
    change('Message', 'Signed.');
    change('Written', '2026-12-14T09:05-08:00');
    await waitFor(() => expect(screen.getByRole<HTMLButtonElement>('button', { name: 'Add' }).disabled).toBe(false));
    click();
    await success();
    expect(field('From').value).toBe('Andrew');
    paste.mockResolvedValueOnce({ ...done, created: false, section: { ...section, from: 'Andrew', written: '2026-12-14T09:20:00-08:00' } });
    change('Message', 'Thanks — countersigned.');
    change('Written', '2026-12-14T09:20-08:00');
    change('Link', 'https://example.com');
    click();
    await success();
    expect(screen.getByRole('status').textContent).toBe('Added Andrew, 2026-12-14 09:20 -08:00.');
    expect(field('From').value).toBe('Sam');
    expect(field('Link').value).toBe('');
    expect(field('Message').value).toBe('');
    expect(document.activeElement).toBe(field('Message'));
    const time = field('Written');
    expect(time.value).toBe('2026-12-14T09:20-08:00');
    expect([time.selectionStart, time.selectionEnd]).toEqual([0, time.value.length]);
    change('Message', 'Draft attached.');
    change('Written', '2026-12-13T18:00-08:00');
    paste.mockResolvedValueOnce({ ...done, section: { ...section, written: '2026-12-13T18:00:00-08:00' }, placement: { at: 'between', later: 2 } });
    click();
    await screen.findByText('Added Sam, 2026-12-13 18:00 -08:00 (placed before 2 later messages).');
    change('Message', 'Hello.');
    paste.mockResolvedValueOnce({ ...done, placement: { at: 'end', reason: 'unparseable', line: 40 } });
    click();
    await screen.findByText("Added at the end: this conversation was edited by hand at line 40, so it couldn't be placed in order.");
  });

  it.each(['seshat_write_unknown', 'seshat_write_may_land', 'lost connection', 'timeout'])('29 %s preserves the draft, replays the submission and clears on 200', async (reason) => {
    const paste = await draft();
    const ids = new Set<string>();
    paste.mockImplementation(async (_, request) => {
      const replayed = ids.has(request.submission);
      ids.add(request.submission);
      if (!replayed) {
        if (reason === 'timeout') throw new RequestTimedOut(20000);
        if (reason === 'lost connection') throw new TypeError('Offline');
        throw failed(reason);
      }
      return { ...done, replayed, changed: false, created: false };
    });
    click();
    await screen.findByText("No answer came, so this may already be added. Try again: it won't be added twice.");
    expect(field('Message').value).toBe('Signed.');
    expect(screen.getByRole('status').textContent).toBe('');
    click();
    await success();
    expect(ids.size).toBe(1);
    expect(paste.mock.calls[1]).toEqual(paste.mock.calls[0]);
    expect(field('Message').value).toBe('');
  });

  it('32 a successful message typed again gets a new submission, kept for confirmation', async () => {
    const paste = await draft();
    click();
    await success();
    paste.mockRejectedValueOnce(duplicate);
    change('Message', 'Signed.');
    change('From', 'Sam');
    click();
    await screen.findByRole('alert');
    click('Add anyway');
    await success();
    const [a, b, c] = paste.mock.calls.map(([, request]) => request.submission);
    expect(b).not.toBe(a);
    expect(c).toBe(b);
  });

  it('37 keeps the submitted time and shows the stored UTC minute', async () => {
    const paste = await draft();
    change('Written', '2026-12-14T17:05:42.918Z');
    paste.mockResolvedValueOnce({ ...done, section: { ...section, written: '2026-12-14T17:05:42+00:00' } });
    click();
    await screen.findByText('Added Sam, 2026-12-14 17:05 +00:00.');
    expect(field('Written').value).toBe('2026-12-14T17:05:42.918Z');
  });
});

describe('Records › correspondence viewer (client#191)', () => {
  const marker = (bytes: number) => `<!-- oneiroi:message ${JSON.stringify({ v: 1, ...section, bytes })} -->`;
  const footer = 'added 2026-12-15 20:00 UTC by Andrew';
  function stored(words: string) {
    const body = `## Sam · 2026-12-14 09:05 -08:00\n\n${words}\n\n<sub>${footer}</sub>\n`;
    return `\n---\n\n${marker(new TextEncoder().encode(body).length)}\n${body}`;
  }

  it('7 jumps by UTF-8 bytes, even over a marker or sub tag in the text', () => {
    const first = stored(`雪だるま ☃️\n---\n\n${marker(0)}\n\n<sub>keep me</sub>`);
    const second = stored('Thanks — countersigned.');
    const { container } = render(wrap(<Conversation text={'# 話\n' + first + second + ' \n\n'} onCite={() => undefined} />));
    const shown = container.textContent!;
    expect(shown).toContain('雪だるま ☃️');
    expect(shown).toContain('Thanks — countersigned.');
    expect(shown).toContain(marker(0));
    expect(shown.match(/oneiroi:message/g)).toHaveLength(1);
    expect(shown).toContain('<sub>keep me</sub>');
    expect(screen.getAllByText(footer, { selector: 'small' })).toHaveLength(2);
  });

  it('keeps everything from a bad marker literal, including later valid sections', () => {
    const tail = stored('Broken') + 'edited' + stored('After');
    const { container } = render(wrap(<Conversation text={stored('Before') + tail} onCite={() => undefined} />));
    expect(container.textContent?.endsWith(tail)).toBe(true);
    expect(screen.getAllByText(footer, { selector: 'small' })).toHaveLength(1);
  });
});
