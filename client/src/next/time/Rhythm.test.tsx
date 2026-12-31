import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { ScheduleToday } from '../../api/types';
import { SubjectContext } from '../state/resident';
import { Rhythm } from './Rhythm';

const today: ScheduleToday = {
  day: '2026-11-10',
  now: '2026-11-10T12:00:00Z',
  timezone: 'Etc/UTC',
  checkins: [{ key: 'c1', label: 'Morning', time: '09:00', parts: ['dates'], prompt: null, last_day: null, last_outcome: null, last_at: null }],
  firings: [],
  last: null,
  next: { label: 'Morning', time: '09:00', tomorrow: true },
  free_times: [{ time: '15:00', due: '2026-11-10T15:00:00Z', today: null }],
  free_time_once: [],
  free_time_last: null,
  quiet: null,
  work_in_quiet_hours: 'held',
  rounds: { every_hours: 4, every_default: true, waking: '08:00-22:00', waking_default: true, waking_from_quiet: false, today: 2, last_at: null },
  dates: [],
  checkin_parts: [{ key: 'dates', label: 'Dates', about: 'what comes up' }],
};

function mount() {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  render(
    <QueryClientProvider client={client}>
      <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>
        <Rhythm />
      </SubjectContext.Provider>
    </QueryClientProvider>,
  );
}

describe('Rhythm', () => {
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it('deletes a check-in only on the second press, and never offers to remove free time', async () => {
    vi.spyOn(api, 'schedule').mockResolvedValue(today);
    const del = vi.spyOn(api, 'deleteCheckin').mockResolvedValue(undefined);
    mount();
    fireEvent.click(await screen.findByRole('button', { name: 'Delete' }));
    expect(del).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole('button', { name: 'Delete Morning' }));
    await waitFor(() => expect(del).toHaveBeenCalledWith('r1', 'c1'));
    expect(screen.queryByRole('button', { name: /Remove/ })).toBeNull();
  });

  it("says a daily slot's words against its due instant, never calling an unrecorded slot missed", async () => {
    vi.spyOn(api, 'schedule').mockResolvedValue({
      ...today,
      free_times: [
        { time: '09:00', due: '2026-11-10T09:00:00Z', today: null },
        { time: '15:00', due: '2026-11-10T15:00:00Z', today: null },
        { time: '10:00', due: '2026-11-10T10:00:00Z', today: 'ran' },
        { time: '11:00', due: '2026-11-10T11:00:00Z', today: 'missed: it began, and no end was recorded' },
      ],
    });
    vi.spyOn(api, 'freeTimeMissed').mockResolvedValue([]);
    mount();
    expect(await screen.findByText(/DUE, NOTHING RECORDED YET/)).toBeTruthy();
    expect(screen.getByText(/NOT YET TODAY/)).toBeTruthy();
    expect(screen.getByText(/RAN TODAY/)).toBeTruthy();
    expect(screen.getByText(/TODAY: MISSED: IT BEGAN, AND NO END WAS RECORDED/)).toBeTruthy();
  });

  it('lists the missed slots with one-off and reason, and hides the list when there are none', async () => {
    vi.spyOn(api, 'schedule').mockResolvedValue(today);
    const row = { at: '', due: '', noticed_at: '2026-11-10T00:00:00Z', session_key: null, turns: 0, did: [] };
    vi.spyOn(api, 'freeTimeMissed').mockResolvedValue([
      { ...row, day: '2026-11-09', slot: '22:30', outcome: "missed: the night's passes began, and free time never followed" },
      { ...row, day: '2026-11-08', slot: 'once 11:00', outcome: 'missed' },
    ]);
    mount();
    expect(await screen.findByText('MISSED')).toBeTruthy();
    expect(screen.getByText("2026-11-09 22:30 · the night's passes began, and free time never followed")).toBeTruthy();
    expect(screen.getByText('2026-11-08 11:00 · one-off')).toBeTruthy();
    cleanup();
    vi.spyOn(api, 'freeTimeMissed').mockResolvedValue([]);
    mount();
    await screen.findByText('FREE TIME · HERS');
    await waitFor(() => expect(api.freeTimeMissed).toHaveBeenCalled());
    expect(screen.queryByText('MISSED')).toBeNull();
  });

  it('adds a free-time slot to the ones she has', async () => {
    vi.spyOn(api, 'schedule').mockResolvedValue(today);
    const set = vi.spyOn(api, 'setFreeTime').mockResolvedValue(undefined);
    mount();
    fireEvent.change(await screen.findByLabelText('A new daily free-time slot'), { target: { value: '20:30' } });
    fireEvent.click(screen.getByRole('button', { name: 'Add a slot' }));
    await waitFor(() => expect(set).toHaveBeenCalledWith('r1', ['15:00', '20:30']));
  });

  it('shows who added families and submits additions only for the new slot', async () => {
    vi.spyOn(api, 'schedule').mockResolvedValue({
      ...today,
      free_times: [{ ...today.free_times[0], surface_additions: ['book'], surface_additions_by: 'resident' }],
      free_time_once: [{ day: today.day, time: '18:00', added_by: 'witness', surface_additions: ['substack'] }],
    });
    const set = vi.spyOn(api, 'setFreeTime').mockResolvedValue(undefined);
    const once = vi.spyOn(api, 'addFreeTimeOnce').mockResolvedValue(undefined);
    mount();

    expect(await screen.findByText(/Expands book \(added by Mira\)/)).toBeTruthy();
    expect(screen.getByText(/Expands substack \(added by you\)/)).toBeTruthy();

    fireEvent.change(screen.getByLabelText('A new daily free-time slot'), { target: { value: '20:30' } });
    fireEvent.change(screen.getByLabelText('Families or selections for the new daily slot'), { target: { value: 'book, substack, book' } });
    fireEvent.click(screen.getByRole('button', { name: 'Add a slot' }));
    await waitFor(() => expect(set).toHaveBeenCalledWith('r1', ['15:00', '20:30'], { '20:30': ['book', 'substack'] }));

    fireEvent.change(screen.getByLabelText('One-off free time at'), { target: { value: '21:30' } });
    fireEvent.change(screen.getByLabelText('Families or selections for one-off free time'), { target: { value: 'journal' } });
    fireEvent.click(screen.getByRole('button', { name: 'Add once' }));
    await waitFor(() => expect(once).toHaveBeenCalledWith('r1', '21:30', null, ['journal']));
  });

  it('sets rounds only with a whole number of hours and a window', async () => {
    vi.spyOn(api, 'schedule').mockResolvedValue(today);
    const set = vi.spyOn(api, 'setRounds').mockResolvedValue(undefined);
    mount();
    const every = await screen.findByLabelText('Every (hours, 0 is off)');
    fireEvent.change(every, { target: { value: 'x' } });
    expect((screen.getByRole('button', { name: 'Set rounds' }) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(every, { target: { value: '6' } });
    fireEvent.click(screen.getByRole('button', { name: 'Set rounds' }));
    await waitFor(() => expect(set).toHaveBeenCalledWith('r1', 6, '08:00-22:00'));
  });

  // The witness, 2026-11-16: the house checks in at once, each with her own words.
  it("keeps this resident's words for a house check-in", async () => {
    vi.spyOn(api, 'schedule').mockResolvedValue(today);
    vi.spyOn(api, 'houseForResident').mockResolvedValue({
      zone: 'America/Los_Angeles',
      checkins: [{ key: 'morning', label: 'Morning', time: '07:30', last_day: null, last_thread: null, last_fired_at: null, prompt: null }],
    });
    const set = vi.spyOn(api, 'setHousePrompt').mockResolvedValue(undefined);
    mount();
    expect(await screen.findByText('HOUSE CHECK-INS')).toBeTruthy();
    expect(screen.getByText(/On the house's clock \(America\/Los_Angeles\)/)).toBeTruthy();
    // Configured as her own check-ins are (sunna#68): Change, her words and her parts.
    expect(screen.getByText('Carries for Mira: only the house check-in line.')).toBeTruthy();
    fireEvent.click(within(screen.getByRole('region', { name: 'House check-ins' })).getByRole('button', { name: 'Change' }));
    fireEvent.change(screen.getByLabelText('What Mira reports'), { target: { value: 'The trials she ran.' } });
    fireEvent.click(within(screen.getByRole('form', { name: "Mira's part in Morning" })).getByRole('checkbox', { name: /Dates/ }));
    fireEvent.click(screen.getByRole('button', { name: 'Save' }));
    await waitFor(() => expect(set).toHaveBeenCalledWith('r1', 'morning', 'The trials she ran.', ['dates']));
  });
  // sunna#173: beside her quiet hours, the witness's setting, shown with none set.
  it('shows work in quiet hours beside her quiet hours and sets it, saying it has no effect with none set', async () => {
    vi.spyOn(api, 'schedule').mockResolvedValue(today);
    const set = vi.spyOn(api, 'setWorkInQuietHours').mockResolvedValue(undefined);
    mount();
    const group = await screen.findByRole('group', { name: 'Work in quiet hours' });
    expect(within(group).getByText(/^Work in quiet hours: held\. Mira's work line is held inside her quiet hours.*With no quiet hours set, it has no effect\.$/)).toBeTruthy();
    expect((within(group).getByRole('button', { name: 'Held' }) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.click(within(group).getByRole('button', { name: 'On' }));
    await waitFor(() => expect(set).toHaveBeenCalledWith('r1', 'on'));
  });

  it('says work in quiet hours is on in the words her line uses, with quiet hours set', async () => {
    vi.spyOn(api, 'schedule').mockResolvedValue({ ...today, quiet: { from: '23:00', to: '07:00' }, work_in_quiet_hours: 'on' });
    mount();
    const group = await screen.findByRole('group', { name: 'Work in quiet hours' });
    expect(within(group).getByText("Work in quiet hours: on. Mira's work line runs through her quiet hours.")).toBeTruthy();
  });
});
