import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api, RequestFailed } from '../../api/client';
import type { MemoryFilingAnswer } from '../../api/types';
import { SubjectContext } from '../state/resident';
import { Correct, MemoryReportsPage, Readback } from './MemoryReports';
import { annotations, memoryReports, readback } from './storyData';

function wrap(children: ReactNode, client = new QueryClient({ defaultOptions: { queries: { retry: false } } })) {
  return (
    <QueryClientProvider client={client}>
      <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>{children}</SubjectContext.Provider>
    </QueryClientProvider>
  );
}

const refused = (status: number, kind: string, meaning: string) => new RequestFailed(status, { kind, site: 'web_memory_reports', meaning, remedy: '', request_id: 'q1' } as never);

const preview: MemoryFilingAnswer = {
  state: 'preview',
  how: 'proposal',
  preview: { effect: 'In place in the common room.', report: memoryReports.filings[1].report, text: 'Memory report: a correction, reason date, about notes, filed 2026-12-11. Account: It was a Tuesday.', confirm: 'a1b2c3d4e5' },
  filing: null,
  proposal: null,
};

// Fill the correction form: the exact words, the new ones, his account.
function fill(old = 'a Monday', next = 'a Tuesday', account = 'It was a Tuesday.') {
  fireEvent.change(screen.getByLabelText('The exact words, as shown'), { target: { value: old } });
  fireEvent.change(screen.getByLabelText('What they should read'), { target: { value: next } });
  fireEvent.change(screen.getByLabelText('Your account'), { target: { value: account } });
}

describe('memory reports (screen:next-records, seshat#134 to #141)', () => {
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it('lists the filings, his corrections of hers and the notices, and opens a filing whole', async () => {
    vi.spyOn(api, 'memoryReports').mockResolvedValue(memoryReports);
    vi.spyOn(api, 'me').mockResolvedValue({ email: 'a@example.com', residents: ['r1'] });
    const onOpen = vi.fn();
    render(wrap(<MemoryReportsPage residentId="r1" onOpen={onOpen} onBack={() => undefined} />));
    const filings = await screen.findByRole('region', { name: 'Filings' });
    expect(filings.textContent).toContain('Correction 3 · notes/the-lake.md · date · by Mira · notice unread');
    expect(filings.textContent).toContain('Not found 2 · a letter about the lake in March');
    const proposals = screen.getByRole('region', { name: 'Your corrections of hers' });
    expect(proposals.textContent).toContain('waiting on Mira');
    expect(proposals.textContent).toContain('declined: “I saw it blue.”');
    expect(screen.queryByRole('region', { name: 'Consents' })).toBeNull();
    fireEvent.click(within(filings).getByRole('button', { name: /Correction 3/ }));
    expect(onOpen).toHaveBeenCalledWith('reports/3');
  });

  // seshat#139: the recipient's act alone opens a notice; listing marks none read.
  it('opens his notice in place, and the list answers with it opened', async () => {
    vi.spyOn(api, 'memoryReports').mockResolvedValue(memoryReports);
    vi.spyOn(api, 'me').mockResolvedValue({ email: 'a@example.com', residents: ['r1'] });
    const opened = { ...memoryReports, notices: memoryReports.notices.map((n) => (n.id === 'filing:3' ? { ...n, read_at: '2026-12-11T13:00:00Z' } : n)) };
    const open = vi.spyOn(api, 'openMemoryNotice').mockResolvedValue(opened);
    render(wrap(<MemoryReportsPage residentId="r1" onOpen={() => undefined} onBack={() => undefined} />));
    const notices = await screen.findByRole('region', { name: 'Notices' });
    expect(notices.textContent).toContain('NOTICES · 1 UNREAD');
    // Only his own unread notice offers it: hers is hers to open.
    expect(within(notices).getAllByRole('button', { name: 'Mark opened' })).toHaveLength(1);
    fireEvent.click(within(notices).getByRole('button', { name: 'Mark opened' }));
    await waitFor(() => expect(open).toHaveBeenCalledWith('r1', 'filing:3'));
    await waitFor(() => expect(notices.textContent).toContain('NOTICES · 0 UNREAD'));
    expect(within(notices).queryByRole('button', { name: 'Mark opened' })).toBeNull();
  });

  it('reads a filing whole: both parts, the platform report as sent, its status, and its notice', async () => {
    vi.spyOn(api, 'memoryReport').mockResolvedValue(readback());
    const bell = vi.spyOn(api, 'needsYou').mockResolvedValue([]);
    const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    // A bell already read: this read opens his notice, so it is read again.
    await client.prefetchQuery({ queryKey: ['resident', 'r1', 'bell'], queryFn: () => api.needsYou('r1') });
    render(wrap(<Readback residentId="r1" n={3} onOpen={() => undefined} onBack={() => undefined} />, client));
    const report = await screen.findByRole('region', { name: 'The platform report' });
    expect(report.textContent).toContain('#41 · NEW');
    expect(report.textContent).toContain('Memory report: a correction, reason date, about notes, filed 2026-12-11. Account: The ice went out');
    expect(screen.getByText(/“a Monday” should read “a Tuesday”/)).toBeTruthy();
    expect(screen.getByLabelText('Its notice').textContent).toMatch(/Its notice to you: opened/);
    await waitFor(() => expect(client.getQueryState(['resident', 'r1', 'bell'])?.isInvalidated).toBe(true));
    expect(bell).toHaveBeenCalledTimes(1);
  });

  it('previews an activation and confirms it on the same witness filing', async () => {
    const data = readback();
    vi.spyOn(api, 'memoryReport').mockResolvedValue({
      ...data, filing: { ...data.filing, filed_by: 'witness' }, effect: { state: 'inactive', text: 'Filed before effects.' },
    });
    const move = vi.spyOn(api, 'moveMemoryEffect').mockResolvedValueOnce({ text: 'Shown beside in duet.', confirm: 'code' }).mockResolvedValueOnce({ text: 'Active.' });
    render(wrap(<Readback residentId="r1" n={3} onOpen={() => undefined} onBack={() => undefined} />));
    fireEvent.click(await screen.findByRole('button', { name: 'Activate' }));
    expect(await screen.findByText('Shown beside in duet.')).toBeTruthy();
    expect(move).toHaveBeenCalledWith('r1', 3, 'activate', undefined);
    fireEvent.click(screen.getByRole('button', { name: 'Confirm activation' }));
    await waitFor(() => expect(move).toHaveBeenCalledWith('r1', 3, 'activate', 'code'));
  });

  it("says the server's line for a filing that isn't there", async () => {
    vi.spyOn(api, 'memoryReport').mockRejectedValue(refused(404, 'seshat_memory_no_filing', 'No memory report 99.'));
    render(wrap(<Readback residentId="r1" n={99} onOpen={() => undefined} onBack={() => undefined} />));
    expect(await screen.findByText('No memory report 99.')).toBeTruthy();
  });

  // Screen rule: "shows the platform report exactly as it will be sent before it goes".
  it('proposes a correction of hers: preview first, exactly as it will be sent, then the same body with its confirm', async () => {
    vi.spyOn(api, 'memoryAnnotations').mockResolvedValue(annotations());
    vi.spyOn(api, 'memoryReports').mockResolvedValue(memoryReports);
    const send = vi
      .spyOn(api, 'correctMemory')
      .mockResolvedValueOnce(preview)
      .mockResolvedValueOnce({ state: 'proposed', how: 'proposal', preview: null, filing: null, proposal: 8 });
    render(wrap(<Correct residentId="r1" subject="notes/the-lake.md" />));
    fireEvent.click(screen.getByRole('button', { name: 'Propose a correction' }));
    await screen.findByLabelText('The exact words, as shown');
    // The open correction form has no "+": its words must stay exact (client#47, 195.8/q2).
    expect(screen.queryByRole('button', { name: 'Add a citation' })).toBeNull();
    fill();
    fireEvent.click(screen.getByRole('button', { name: 'Preview the report' }));
    const body = { subject: 'notes/the-lake.md', version: annotations().version, old: 'a Monday', new: 'a Tuesday', reason: 'date', account: 'It was a Tuesday.' };
    await waitFor(() => expect(send).toHaveBeenCalledWith('r1', body));
    expect((await screen.findByLabelText('The report as it will be sent')).textContent).toBe(preview.preview?.text);
    fireEvent.click(screen.getByRole('button', { name: 'Propose it' }));
    await waitFor(() => expect(send).toHaveBeenLastCalledWith('r1', { ...body, confirm: 'a1b2c3d4e5' }));
    expect((await screen.findByRole('status')).textContent).toContain('Proposed to Mira as proposal #8: it waits on her answer.');
  });

  it('corrects his own human/ document in place', async () => {
    vi.spyOn(api, 'memoryAnnotations').mockResolvedValue(annotations('human/andrew/trip.md'));
    vi.spyOn(api, 'memoryReports').mockResolvedValue(memoryReports);
    vi.spyOn(api, 'correctMemory')
      .mockResolvedValueOnce({ ...preview, how: 'in_place' })
      .mockResolvedValueOnce({ state: 'filed', how: 'in_place', preview: null, filing: readback(memoryReports.filings[0]), proposal: null });
    const onOpen = vi.fn();
    render(wrap(<Correct residentId="r1" subject="human/andrew/trip.md" onOpen={onOpen} />));
    fireEvent.click(screen.getByRole('button', { name: 'Correct' }));
    await screen.findByLabelText('The exact words, as shown');
    fill('2019', '2018');
    fireEvent.click(screen.getByRole('button', { name: 'Preview the report' }));
    fireEvent.click(await screen.findByRole('button', { name: 'Correct it' }));
    expect((await screen.findByRole('status')).textContent).toContain('Corrected in place: correction 4.');
    fireEvent.click(screen.getByRole('button', { name: 'Read it' }));
    expect(onOpen).toHaveBeenCalledWith('reports/4');
  });

  // A refused attempt sends nothing; the line is the server's, by its check, and what was typed is kept.
  it("shows a refusal as the server's line and keeps what was typed", async () => {
    vi.spyOn(api, 'memoryAnnotations').mockResolvedValue(annotations());
    vi.spyOn(api, 'memoryReports').mockResolvedValue(memoryReports);
    vi.spyOn(api, 'correctMemory').mockRejectedValue(refused(422, 'seshat_memory_private_words', 'The account holds a path (private_words): name what happened without it.'));
    render(wrap(<Correct residentId="r1" subject="notes/the-lake.md" />));
    fireEvent.click(screen.getByRole('button', { name: 'Propose a correction' }));
    await screen.findByLabelText('The exact words, as shown');
    fill('a Monday', 'a Tuesday', 'See notes/the-lake.md');
    fireEvent.click(screen.getByRole('button', { name: 'Preview the report' }));
    expect(await screen.findByText(/The account holds a path/)).toBeTruthy();
    expect((screen.getByLabelText('Your account') as HTMLTextAreaElement).value).toBe('See notes/the-lake.md');
    expect(screen.queryByLabelText('The report as it will be sent')).toBeNull();
  });

  it('reads the record and its version again when it moved past the version shown (409)', async () => {
    const versions = vi.spyOn(api, 'memoryAnnotations').mockResolvedValue(annotations());
    vi.spyOn(api, 'memoryReports').mockResolvedValue(memoryReports);
    vi.spyOn(api, 'correctMemory').mockRejectedValue(refused(409, 'seshat_memory_moved', 'The record moved: it holds version b2c3 now.'));
    render(wrap(<Correct residentId="r1" subject="notes/the-lake.md" />));
    fireEvent.click(screen.getByRole('button', { name: 'Propose a correction' }));
    await screen.findByLabelText('The exact words, as shown');
    fill();
    fireEvent.click(screen.getByRole('button', { name: 'Preview the report' }));
    expect(await screen.findByText(/The record moved/)).toBeTruthy();
    await waitFor(() => expect(versions).toHaveBeenCalledTimes(2));
  });

  it("offers no correction on a record that isn't correctable", async () => {
    vi.spyOn(api, 'memoryAnnotations').mockResolvedValue({ ...annotations('keepsakes/first-letter.md'), version: null });
    vi.spyOn(api, 'memoryReports').mockResolvedValue(memoryReports);
    render(wrap(<Correct residentId="r1" subject="keepsakes/first-letter.md" />));
    fireEvent.click(screen.getByRole('button', { name: 'Propose a correction' }));
    expect(await screen.findByText("This record can't be corrected here.")).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Preview the report' })).toBeNull();
  });
});
