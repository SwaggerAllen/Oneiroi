import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api, RequestFailed, type Agreement, type RecordClassProposal } from '../../api/client';
import { waitingOn } from './classify';
import { RecordClass } from './ProposeClass';

function wrap(children: ReactNode) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return <QueryClientProvider client={client}>{children}</QueryClientProvider>;
}

const proposal = (kind: RecordClassProposal['kind'], id: string, domain: string | null, person: string | null = null): RecordClassProposal => ({
  kind,
  id,
  domain,
  person,
  note: 'it is about work',
  proposed_at: '2026-12-04T10:00:00Z',
});

const agreement = { domains: [{ domain: 'work' }, { domain: 'health' }] } as unknown as Agreement;

describe('waitingOn', () => {
  it('finds the proposal on this record alone, by kind and id', () => {
    const ps = [proposal('letter', '3', 'work'), proposal('journal', '2026-12-04/3', null)];
    expect(waitingOn(ps, 'journal', '2026-12-04/3')?.domain).toBeNull();
    expect(waitingOn(ps, 'letter', '3')?.domain).toBe('work');
    expect(waitingOn(ps, 'self_letter', '3')).toBeNull();
    expect(waitingOn(undefined, 'letter', '3')).toBeNull();
  });
});

// kumbukumbu#135: the witness proposes a record's classification as he
// does a document's (seshat#103); it waits on her answer.
describe('a record classification proposal', () => {
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it('shows the one waiting on this record, and offers to propose again', async () => {
    vi.spyOn(api, 'recordClassificationProposals').mockResolvedValue([proposal('letter', '7', 'work', 'resident:r1'), proposal('letter', '8', null)]);
    render(wrap(<RecordClass residentId="r1" kind="letter" id="7" name="Mira" />));
    expect(await screen.findByText(/Proposed: work, waiting on Mira \(Mira's\)/)).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Propose again' })).toBeTruthy();
  });

  it('with nothing waiting, offers a first proposal', async () => {
    const read = vi.spyOn(api, 'recordClassificationProposals').mockResolvedValue([proposal('letter', '8', 'work')]);
    render(wrap(<RecordClass residentId="r1" kind="letter" id="7" name="Mira" />));
    await waitFor(() => expect(read).toHaveBeenCalled());
    expect(screen.queryByText(/Proposed:/)).toBeNull();
    expect(screen.getByRole('button', { name: 'Propose a domain' })).toBeTruthy();
  });

  it('offers the declared domains and the common room, and sends kind, id, domain, whose and why', async () => {
    vi.spyOn(api, 'recordClassificationProposals').mockResolvedValue([]);
    vi.spyOn(api, 'agreement').mockResolvedValue(agreement);
    const send = vi.spyOn(api, 'proposeRecordClassification').mockResolvedValue({ kind: 'journal', record_id: '2026-12-04/3', domain: 'work' });
    render(wrap(<RecordClass residentId="r1" kind="journal" id="2026-12-04/3" name="Mira" />));
    fireEvent.click(screen.getByRole('button', { name: 'Propose a domain' }));
    const domain = screen.getByRole('combobox', { name: 'Domain' }) as HTMLSelectElement;
    await waitFor(() => expect(domain.options.length).toBe(3));
    expect([...domain.options].map((o) => o.text)).toEqual(['the common room', 'health', 'work']);
    fireEvent.change(domain, { target: { value: 'work' } });
    fireEvent.change(screen.getByRole('combobox', { name: 'Whose life' }), { target: { value: 'resident' } });
    fireEvent.change(screen.getByRole('textbox', { name: 'Why' }), { target: { value: ' about the job ' } });
    fireEvent.click(screen.getByRole('button', { name: 'Propose' }));
    await waitFor(() => expect(send).toHaveBeenCalledWith('r1', 'journal', '2026-12-04/3', 'work', 'resident', 'about the job'));
  });

  it('proposes the common room with no domain', async () => {
    vi.spyOn(api, 'recordClassificationProposals').mockResolvedValue([]);
    vi.spyOn(api, 'agreement').mockResolvedValue(agreement);
    const send = vi.spyOn(api, 'proposeRecordClassification').mockResolvedValue({ kind: 'self_letter', record_id: '2', domain: null });
    render(wrap(<RecordClass residentId="r1" kind="self_letter" id="2" name="Mira" />));
    fireEvent.click(screen.getByRole('button', { name: 'Propose a domain' }));
    expect(screen.queryByRole('combobox', { name: 'Whose life' })).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Propose' }));
    await waitFor(() => expect(send).toHaveBeenCalledWith('r1', 'self_letter', '2', null, 'witness', ''));
  });

  it("says the server's refusal, by the check that refused it", async () => {
    vi.spyOn(api, 'recordClassificationProposals').mockResolvedValue([]);
    vi.spyOn(api, 'agreement').mockResolvedValue(agreement);
    vi.spyOn(api, 'proposeRecordClassification').mockRejectedValue(
      new RequestFailed(422, {
        kind: 'kumbukumbu_no_such_record',
        meaning: 'she has no record of that kind with that id (kumbukumbu#135)',
        remedy: 'read the id off the record: a journal row as <day>/<n>, a letter by its number',
        request_id: 'x',
      }),
    );
    render(wrap(<RecordClass residentId="r1" kind="letter" id="99" name="Mira" />));
    fireEvent.click(screen.getByRole('button', { name: 'Propose a domain' }));
    fireEvent.click(screen.getByRole('button', { name: 'Propose' }));
    expect(await screen.findByText(/she has no record of that kind with that id \(kumbukumbu#135\)/)).toBeTruthy();
    // The form stays open on a refusal, so it can be put right.
    expect(screen.getByRole('combobox', { name: 'Domain' })).toBeTruthy();
  });
});
