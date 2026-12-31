import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { api, type Invite, type Platform } from '../../api/client';
import type { LetterRepair, SnapshotVerify, TriagedReport } from '../../api/types';
import { SubjectContext } from '../state/resident';
import { candidateRequest, draftOf, foldLine, letterLines, matchLine, numberRuns, rebuildLine, skuOf, snapshotLine, standing } from './logic';
import { Operator } from './Operator';

const platform: Platform = {
  gate: { state: 'invite', note: 'the alpha', set_by: null, set_at: null },
  roles: [
    {
      account_id: 'a1',
      email: 'op@example.com',
      role: 'super_admin',
      note: null,
      granted_by: null,
      granted_at: '2026-10-01T00:00:00Z',
    },
    {
      account_id: 'a2',
      email: 'help@example.com',
      role: 'admin',
      note: 'support',
      granted_by: 'a1',
      granted_at: '2026-10-02T00:00:00Z',
    },
  ],
  triage: {
    slug: 'mira',
    from: 'setting',
    note: null,
    set_by: 'a1',
    set_at: null,
  },
  restarts: [],
};

const defaults = {
  plan: 'alpha',
  price_nanos: 20_000_000_000,
  discount_pct: 100,
  term_days: 90,
  uses: 1,
  expires_at: null,
};
const invite: Invite = {
  id: 'i1',
  plan: 'alpha',
  list_price_nanos: 20_000_000_000,
  discount_pct: 100,
  price_nanos: 0,
  term_days: 90,
  uses: 1,
  redeemed: 0,
  expires_at: null,
  note: 'for Sam',
  issued_at: '2026-11-01T00:00:00Z',
  revoked_at: null,
  revoke_note: null,
};
const report: TriagedReport = {
  number: 7,
  kind: 'bug',
  surface: 'chat',
  body: 'It froze.',
  trace_id: 't-1',
  author_kind: 'witness',
  author_id: null,
  account_id: 'a-1',
  resident_id: null,
  status: 'new',
  note: null,
  filed_at: '2026-11-09T00:00:00Z',
  moved_at: null,
  moved_by: null,
  candidate: null,
  memory: null,
};

function mount() {
  const client = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  });
  render(
    <QueryClientProvider client={client}>
      <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
        <Operator />
      </SubjectContext.Provider>
    </QueryClientProvider>,
  );
}

const tab = (name: string) => fireEvent.click(screen.getByRole('radio', { name }));

describe('next Operator', () => {
  beforeEach(() => {
    vi.spyOn(api, 'platform').mockResolvedValue(platform);
    vi.spyOn(api, 'opsFailures').mockResolvedValue({
      failures: [],
      discarded_jobs: [],
    } as unknown as Awaited<ReturnType<typeof api.opsFailures>>);
    vi.spyOn(api, 'heartbeats').mockResolvedValue([]);
    vi.spyOn(api, 'invites').mockResolvedValue({ invites: [invite], defaults });
    vi.spyOn(api, 'allFeedback').mockResolvedValue([report]);
  });
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it('reads retrieval pattern counts only after the operator chooses a resident', async () => {
    const residents = vi.spyOn(api, 'opsResidents').mockResolvedValue({
      residents: [{ id: 'r1', name: 'Mira', household: 'strut', witness: 'Andrew', snapshotted: true }],
    });
    const counts = vi.spyOn(api, 'opsRetrievalPatterns').mockResolvedValue({
      counts: [],
      summary: { misses: 0, unknown_by_reason: [], incomplete_by_tool: [] },
      unproven_tools: [],
    });
    mount();
    tab('Triage');
    expect(residents).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole('button', { name: 'View counts by resident' }));
    const choice = await screen.findByRole('combobox', { name: 'Resident' });
    expect(counts).not.toHaveBeenCalled();
    fireEvent.change(choice, { target: { value: 'r1' } });
    expect(await screen.findByText('Misses (lower bound) · 0')).toBeTruthy();
    expect(counts).toHaveBeenCalledWith('r1');
  });

  it('issues a code from the defaults with a note, and shows it once with Copy', async () => {
    const issue = vi.spyOn(api, 'issueInvite').mockResolvedValue({ id: 'i2', code: 'ABCD-EFGH' });
    mount();
    tab('Invites');
    const form = await screen.findByRole('region', { name: 'Issue a code' });
    const submit = within(form).getByRole('button', {
      name: 'Issue a code',
    }) as HTMLButtonElement;
    expect(submit.disabled).toBe(true);
    fireEvent.change(within(form).getByLabelText("Who it's for, or why (required)"), { target: { value: 'for Ana' } });
    fireEvent.change(within(form).getByLabelText('Uses'), {
      target: { value: '3' },
    });
    fireEvent.click(submit);
    await waitFor(() =>
      expect(issue).toHaveBeenCalledWith({
        note: 'for Ana',
        plan: 'alpha',
        price_cents: 2000,
        discount_pct: 100,
        term_days: 90,
        uses: 3,
      }),
    );
    const shown = await screen.findByRole('region', { name: 'The new code' });
    expect(within(shown).getByText('ABCD-EFGH')).toBeTruthy();
    expect(within(shown).getByRole('button', { name: 'Copy' })).toBeTruthy();
  });

  it('revokes a code only with a note', async () => {
    const revoke = vi.spyOn(api, 'revokeInvite').mockResolvedValue(undefined);
    mount();
    tab('Invites');
    const codes = await screen.findByRole('region', { name: 'Codes issued' });
    fireEvent.click(await within(codes).findByRole('button', { name: 'Revoke' }));
    const confirm = within(codes).getByRole('button', {
      name: 'Revoke the code “for Sam”',
    }) as HTMLButtonElement;
    expect(confirm.disabled).toBe(true);
    fireEvent.change(within(codes).getByRole('textbox', { name: /Why revoke/ }), { target: { value: 'not needed' } });
    fireEvent.click(confirm);
    await waitFor(() => expect(revoke).toHaveBeenCalledWith('i1', 'not needed'));
  });

  it('grants a role by email with a note, and revokes one with its own', async () => {
    const grant = vi.spyOn(api, 'grantRole').mockResolvedValue(undefined);
    const revoke = vi.spyOn(api, 'revokeRole').mockResolvedValue(undefined);
    mount();
    tab('Roles');
    const form = await screen.findByRole('region', { name: 'Grant a role' });
    fireEvent.change(within(form).getByLabelText('Account email'), {
      target: { value: 'next@example.com' },
    });
    fireEvent.change(within(form).getByLabelText('Role'), {
      target: { value: 'super_admin' },
    });
    fireEvent.change(within(form).getByLabelText('Why (recorded with the grant)'), { target: { value: 'hand-off' } });
    fireEvent.click(within(form).getByRole('button', { name: 'Grant' }));
    await waitFor(() => expect(grant).toHaveBeenCalledWith('next@example.com', 'super_admin', 'hand-off'));
    expect(await screen.findByText('Granted Super admin to next@example.com.')).toBeTruthy();

    const roles = screen.getByRole('region', { name: 'Platform roles' });
    fireEvent.click(within(roles).getAllByRole('button', { name: 'Revoke' })[1]);
    fireEvent.change(within(roles).getByRole('textbox', { name: /Why revoke/ }), { target: { value: 'left' } });
    fireEvent.click(
      within(roles).getByRole('button', {
        name: 'Revoke Admin from help@example.com',
      }),
    );
    await waitFor(() => expect(revoke).toHaveBeenCalledWith('a2', 'admin', 'left'));
  });

  it("says the server's refusal and keeps what was typed", async () => {
    vi.spyOn(api, 'grantRole').mockRejectedValue(new Error('No such account.'));
    mount();
    tab('Roles');
    const form = await screen.findByRole('region', { name: 'Grant a role' });
    fireEvent.change(within(form).getByLabelText('Account email'), {
      target: { value: 'nobody@example.com' },
    });
    fireEvent.change(within(form).getByLabelText('Why (recorded with the grant)'), { target: { value: 'try' } });
    fireEvent.click(within(form).getByRole('button', { name: 'Grant' }));
    expect(await screen.findByText('No such account.')).toBeTruthy();
    expect((within(form).getByLabelText('Account email') as HTMLInputElement).value).toBe('nobody@example.com');
  });

  it('sets the triage desk, or nobody, with a note', async () => {
    const set = vi.spyOn(api, 'setTriage').mockResolvedValue({
      slug: null,
      from: 'setting',
      note: 'x',
      set_by: 'a1',
      set_at: null,
    });
    mount();
    tab('Triage');
    const desk = await screen.findByRole('region', { name: 'Triage desk' });
    expect(await within(desk).findByText('mira')).toBeTruthy();
    fireEvent.change(within(desk).getByLabelText('Why (recorded with the change)'), { target: { value: 'away' } });
    fireEvent.click(within(desk).getByRole('button', { name: 'Nobody' }));
    await waitFor(() => expect(set).toHaveBeenCalledWith(null, 'away'));
  });

  it('opens a report with what the platform logged, and moves it with a note the reporter reads', async () => {
    vi.spyOn(api, 'feedbackReport').mockResolvedValue({
      ...report,
      failures: [
        {
          at: '2026-11-09T00:00:01Z',
          level: 'error',
          component: 'chat',
          error_kind: 'timeout',
          error_site: 'stream',
          message: 'gave up',
        },
      ],
    });
    const move = vi.spyOn(api, 'moveFeedback').mockResolvedValue(undefined);
    mount();
    tab('Triage');
    fireEvent.click(await screen.findByRole('button', { name: /#7 problem/ }));
    const open = await screen.findByLabelText('Report 7');
    expect(within(open).getByRole('list', { name: 'What the platform logged' }).textContent).toContain('gave up');
    const mark = within(open).getByRole('button', {
      name: 'Mark in work',
    }) as HTMLButtonElement;
    expect(mark.disabled).toBe(true);
    expect(within(open).queryByRole('button', { name: 'Mark new' })).toBeNull();
    fireEvent.change(within(open).getByLabelText('A note the reporter reads (required)'), { target: { value: 'looking' } });
    fireEvent.click(mark);
    await waitFor(() => expect(move).toHaveBeenCalledWith(7, 'in_work', 'looking'));
  });

  // gaia#67, #68: a memory report is a third kind on the same list, never the private words.
  it('lists a memory report by its entry and opens it with the text the platform got', async () => {
    const memory = { kind: 'correction' as const, reason: 'date', other: null, record_kind: 'journal_row', day: '2026-12-11', text: 'Memory report: a correction, reason date, about a journal row, filed 2026-12-11. Account: A date was wrong.' };
    const filed = { ...report, number: 9, kind: 'memory_report' as const, body: 'A date was wrong.', surface: null, trace_id: null, memory };
    vi.mocked(api.allFeedback).mockResolvedValue([filed]);
    vi.spyOn(api, 'feedbackReport').mockResolvedValue({ ...filed, failures: [] });
    mount();
    tab('Triage');
    const row = await screen.findByRole('button', { name: /#9 memory report/ });
    expect(screen.getByText('correction · date · journal_row · 2026-12-11')).toBeTruthy();
    fireEvent.click(row);
    const open = await screen.findByLabelText('Report 9');
    expect(within(open).getByLabelText('Memory report').textContent).toContain('correction · date · journal_row');
    expect(open.textContent).toContain('Memory report: a correction, reason date, about a journal row, filed 2026-12-11. Account: A date was wrong.');
    // It moves and converts as every report does.
    expect(within(open).getByRole('button', { name: 'Mark in work' })).toBeTruthy();
    expect(within(open).getByRole('form', { name: 'Triage candidate for report 9' })).toBeTruthy();
  });

  it('shows consented words as plain text beside the list row and opened report, and drops them after revocation', async () => {
    const memory = { kind: 'not_found' as const, reason: 'never_found', other: null, record_kind: 'record', day: '2026-12-11', text: 'A date could not be found.' };
    const filed = { ...report, number: 9, kind: 'memory_report' as const, body: memory.text, surface: null, trace_id: null, memory };
    const consent = { text: 'Mira and Andrew consented since 2026-12-11T10:00:01Z', body: 'When? 2026-12-11T10:00:01Z\n  transcript/s#1\n[open](https://example.org)' };
    const revoked = { ...filed, consent: { text: 'Andrew revoked on 2026-12-12. Mira consented on 2026-12-11.' } };
    vi.mocked(api.allFeedback).mockResolvedValueOnce([{ ...filed, consent }]).mockResolvedValue([revoked]);
    vi.spyOn(api, 'feedbackReport').mockResolvedValueOnce({ ...filed, consent, failures: [] }).mockResolvedValue({ ...revoked, failures: [] });
    mount();
    tab('Triage');
    const row = await screen.findByRole('button', { name: /#9 memory report/ });
    const part = await screen.findByRole('region', { name: 'Private part consent' });
    expect(part.textContent).toContain('Consented private part');
    expect(part.textContent).toContain(new Date('2026-12-11T10:00:01Z').toLocaleString());
    expect(part.textContent).toContain(consent.body);
    expect(within(part).queryByRole('link')).toBeNull();
    fireEvent.click(row);
    const open = await screen.findByLabelText('Report 9');
    expect(within(open).getByText(memory.text)).toBeTruthy();
    expect(within(open).getByLabelText('Private part consent').textContent).toContain(consent.body);
    fireEvent.click(row);
    expect(await screen.findByText(revoked.consent.text)).toBeTruthy();
    expect(screen.queryByText(/transcript\/s#1/)).toBeNull();
    fireEvent.click(row);
    expect((await screen.findByLabelText('Report 9')).textContent).toContain(revoked.consent.text);
    expect(screen.queryByText(/transcript\/s#1/)).toBeNull();
  });

  // gaia#66: a report converts into a triage candidate, shown where the report is read.
  it('converts an opened report into a triage candidate with what it names and a note, and shows it', async () => {
    vi.spyOn(api, 'feedbackReport').mockResolvedValue({ ...report, failures: [] });
    const convert = vi.spyOn(api, 'convertFeedback').mockResolvedValue(undefined);
    const move = vi.spyOn(api, 'moveFeedback');
    mount();
    tab('Triage');
    fireEvent.click(await screen.findByRole('button', { name: /#7 problem/ }));
    const form = await screen.findByRole('form', { name: 'Triage candidate for report 7' });
    expect(form.textContent).toContain('Not converted into a triage candidate.');
    const submit = within(form).getByRole('button', { name: 'Convert' }) as HTMLButtonElement;
    fireEvent.change(within(form).getByLabelText('Disposition'), { target: { value: 'duplicate' } });
    fireEvent.change(within(form).getByLabelText('Why this disposition (required)'), { target: { value: 'same freeze' } });
    // A duplicate names the report it repeats before it can be sent.
    expect(submit.disabled).toBe(true);
    fireEvent.change(within(form).getByLabelText('The report it repeats (number)'), { target: { value: '#3' } });
    expect(submit.disabled).toBe(false);
    fireEvent.click(submit);
    await waitFor(() => expect(convert).toHaveBeenCalledWith(7, { disposition: 'duplicate', duplicate_of: 3, note: 'same freeze' }));
    expect(move).not.toHaveBeenCalled();
  });

  it('shows a converted report its candidate in the list and when opened', async () => {
    const candidate = {
      source: 7,
      disposition: 'already_delivered' as const,
      duplicate_of: null,
      delivered_by: '#187',
      task: null,
      note: 'shipped',
      by: 'witness:a1',
      at: '2026-11-10T00:00:00Z',
    };
    vi.mocked(api.allFeedback).mockResolvedValue([{ ...report, candidate }]);
    vi.spyOn(api, 'feedbackReport').mockResolvedValue({ ...report, candidate, failures: [] });
    mount();
    tab('Triage');
    fireEvent.click(await screen.findByRole('button', { name: /#7 problem.*already delivered/ }));
    const form = await screen.findByRole('form', { name: 'Triage candidate for report 7' });
    expect(form.textContent).toContain('Triage candidate from #7: already delivered by #187: shipped');
    expect(within(form).getByRole('button', { name: 'Convert again' })).toBeTruthy();
  });
});

describe('operator logic', () => {
  it('builds a conversion only with what its disposition names and a note', () => {
    expect(candidateRequest('needs_investigation', '', 'looking')).toEqual({ disposition: 'needs_investigation', note: 'looking' });
    expect(candidateRequest('needs_investigation', '', ' ')).toBeNull();
    expect(candidateRequest('duplicate', 'three', 'same')).toBeNull();
    expect(candidateRequest('duplicate', '#3', 'same')).toEqual({ disposition: 'duplicate', duplicate_of: 3, note: 'same' });
    expect(candidateRequest('already_delivered', '', 'done')).toBeNull();
    expect(candidateRequest('already_delivered', ' gaia#20 ', 'done')).toEqual({ disposition: 'already_delivered', delivered_by: 'gaia#20', note: 'done' });
    expect(candidateRequest('accepted_as_task', '0', 'ours')).toBeNull();
    expect(candidateRequest('accepted_as_task', '23', 'ours')).toEqual({ disposition: 'accepted_as_task', task: 23, note: 'ours' });
  });

  it('builds the request from a draft, and refuses one without a note or with a bad number', () => {
    const d = draftOf(defaults);
    expect(skuOf(d)).toBeNull();
    expect(skuOf({ ...d, note: 'x', expires: '2026-12-01' })).toMatchObject({
      note: 'x',
      price_cents: 2000,
      expires_at: new Date('2026-12-01').toISOString(),
    });
    expect(skuOf({ ...d, note: 'x', uses: 'two' })).toBeNull();
    expect(skuOf({ ...d, note: 'x', uses: '' })).toBeNull();
  });

  it('says where a code stands', () => {
    const now = new Date('2026-11-10T00:00:00Z');
    expect(standing(invite, now)).toBe('0 of 1 used');
    expect(standing({ ...invite, redeemed: 1 }, now)).toBe('spent');
    expect(standing({ ...invite, expires_at: '2026-11-01T00:00:00Z' }, now)).toBe('expired');
    expect(standing({ ...invite, revoked_at: '2026-11-02T00:00:00Z' }, now)).toBe('revoked');
  });

  // client#25: each resident's snapshot, verified or rebuilt from the operator's surface.
  describe('Residents', () => {
    const verify: SnapshotVerify = {
      resident_id: 'r1',
      snapshot: { present: true, version: 410, decodes: true, error: null },
      head: 412,
      events_folded: 412,
      ms: 85,
      matches: false,
      differences: [{ field: 'letters', detail: 'letters: 412 entries rebuilt, 410 in snapshot' }],
    };
    beforeEach(() => {
      vi.spyOn(api, 'operatorQueue').mockResolvedValue({ open: [], closed: [] });
      vi.spyOn(api, 'opsResidents').mockResolvedValue({ residents: [{ id: 'r1', name: 'Mira', household: 'strut', witness: 'Andrew', snapshotted: true }] });
    });
    afterEach(() => {
      cleanup();
      vi.restoreAllMocks();
    });

    it('lists every resident with her household, witness and id, and verifies her snapshot, showing each difference', async () => {
      const call = vi.spyOn(api, 'verifySnapshot').mockResolvedValue(verify);
      mount();
      tab('Residents');
      const row = await screen.findByRole('group', { name: 'Mira' });
      expect(within(row).getByText('r1')).toBeTruthy();
      expect(row.textContent).toContain('strut · witnessed by Andrew');
      fireEvent.click(within(row).getByRole('button', { name: 'Verify snapshot' }));
      const shown = await within(row).findByRole('status', { name: 'Verified' });
      expect(call).toHaveBeenCalledWith('r1');
      expect(shown.textContent).toContain('Snapshot at version 410, decodes');
      expect(shown.textContent).toContain('Differs from the state rebuilt from the stream in 1 field');
      expect(shown.textContent).toContain('letters: 412 entries rebuilt, 410 in snapshot');
      expect(shown.textContent).toContain('412 events folded to head 412 in 85 ms');
    });

    it('says a snapshot that will not decode, and compares nothing', async () => {
      vi.spyOn(api, 'verifySnapshot').mockResolvedValue({ ...verify, snapshot: { present: true, version: 300, decodes: false, error: 'unknown key :lettres' }, matches: null, differences: [] });
      mount();
      tab('Residents');
      fireEvent.click(await screen.findByRole('button', { name: 'Verify snapshot' }));
      const shown = await screen.findByRole('status', { name: 'Verified' });
      expect(shown.textContent).toContain('does not decode: unknown key :lettres');
      expect(shown.textContent).toContain('Not compared: the snapshot does not decode');
    });

    it('rebuilds only on the second press, then shows previous and recorded versions', async () => {
      const call = vi.spyOn(api, 'rebuildSnapshot').mockResolvedValue({ resident_id: 'r1', previous: { present: true, version: 300, decodes: false }, recorded_version: 412, events_folded: 412, ms: 120 });
      mount();
      tab('Residents');
      fireEvent.click(await screen.findByRole('button', { name: 'Rebuild snapshot' }));
      expect(call).not.toHaveBeenCalled();
      fireEvent.click(screen.getByRole('button', { name: "Rebuild Mira's snapshot" }));
      const shown = await screen.findByRole('status', { name: 'Rebuilt' });
      expect(call).toHaveBeenCalledWith('r1');
      expect(shown.textContent).toContain('version 300 (did not decode) → version 412');
      expect(shown.textContent).toContain('412 events folded in 120 ms');
    });

    it("shows the server's refusal in the row", async () => {
      vi.spyOn(api, 'rebuildSnapshot').mockRejectedValue(Object.assign(new Error('Mira is not snapshotted.'), { status: 422, kind: 'ops_snapshot_not_snapshotted' }));
      mount();
      tab('Residents');
      fireEvent.click(await screen.findByRole('button', { name: 'Rebuild snapshot' }));
      fireEvent.click(screen.getByRole('button', { name: "Rebuild Mira's snapshot" }));
      expect((await screen.findByRole('status')).textContent).toContain('not snapshotted');
    });

    // apsu#54, kumbukumbu#130: her letters against her memory stream.
    const letters: LetterRepair = {
      resident_id: 'r1',
      mode: 'verify',
      letters: 2326,
      reads: 410,
      left_to_projector: 0,
      rows_before: 2390,
      rows_after: 2326,
      stale: Array.from({ length: 64 }, (_, i) => 2327 + i),
      missing: [],
      differing: [],
      matches: false,
      ms: 900,
    };

    it('verifies her letters, naming the rows with no event as runs', async () => {
      const call = vi.spyOn(api, 'verifyLetters').mockResolvedValue(letters);
      mount();
      tab('Residents');
      fireEvent.click(await screen.findByRole('button', { name: 'Verify letters' }));
      const shown = await screen.findByRole('status', { name: 'Letters verified' });
      expect(call).toHaveBeenCalledWith('r1');
      expect(shown.textContent).toContain('Verified, nothing written: 2390 rows before, 2326 from her memory stream');
      expect(shown.textContent).toContain('Rows with no event: #2327–#2390');
      expect(shown.textContent).toContain('2326 letters and 410 reads folded in 900 ms');
    });

    it('rebuilds her letters only on the second press', async () => {
      const call = vi.spyOn(api, 'rebuildLetters').mockResolvedValue({ ...letters, mode: 'rebuild' });
      mount();
      tab('Residents');
      fireEvent.click(await screen.findByRole('button', { name: 'Rebuild letters' }));
      expect(call).not.toHaveBeenCalled();
      fireEvent.click(screen.getByRole('button', { name: "Rebuild Mira's letters" }));
      const shown = await screen.findByRole('status', { name: 'Letters rebuilt' });
      expect(call).toHaveBeenCalledWith('r1');
      expect(shown.textContent).toContain('Rebuilt: 2390 rows before');
    });

    it('says letter numbers as runs, and a clean fold plainly', () => {
      expect(numberRuns([9, 4, 5, 6, 2])).toBe('#2, #4–#6, #9');
      expect(numberRuns([])).toBe('none');
      const clean = letterLines({ ...letters, rows_before: 3, rows_after: 3, stale: [], matches: true, letters: 1, reads: 1, left_to_projector: 1 });
      expect(clean).toContain('Her rows are her memory stream’s letters');
      expect(clean[clean.length - 1]).toBe('1 letter and 1 read folded in 900 ms; 1 not yet projected, left to the projector');
    });

    it('says each shape in words', () => {
      expect(snapshotLine({ present: false, version: null, decodes: false })).toBe('No snapshot saved');
      expect(matchLine({ ...verify, matches: true, differences: [] })).toBe('Matches the state rebuilt from the stream');
      expect(matchLine({ ...verify, snapshot: { ...verify.snapshot, present: false }, matches: null })).toBe('Not compared: there is no snapshot');
      expect(rebuildLine({ previous: { present: false, version: null, decodes: false }, recorded_version: null })).toBe('no snapshot → none recorded (not snapshotted, or an empty stream)');
      expect(foldLine(1, 3)).toBe('1 event folded in 3 ms');
    });
  });
});
