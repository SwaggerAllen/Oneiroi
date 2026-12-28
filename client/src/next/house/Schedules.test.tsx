import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { installApi, fail, type ApiMocks } from '../../stories/mockApi';
import { Routed } from '../state/Routed';
import { SubjectContext, type Subject } from '../state/resident';
import { TemplateSchedules } from './Schedules';
import { declaredFor, ENDS_LINE, openRoles, settingsBody } from './scheduleText';
import { pluggedOverview, pluginApi } from './pluginStoryData';

// Schedules that name a template (sunna/checkins#3, #6; screen:next-time).

const WORK: Subject = { id: 'work', slug: 'work', name: 'Work', kind: 'work' };

function mount(node: ReactNode, mocks: ApiMocks = {}) {
  installApi({ ...pluginApi, ...mocks });
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <Routed>
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={WORK}>{node}</SubjectContext.Provider>
      </QueryClientProvider>
    </Routed>,
  );
}

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});


describe('schedules that name a template (sunna/checkins#3)', () => {
  it('A56: a schedule shows its key, label, time, clock, template and project, and no plugin', async () => {
    mount(<TemplateSchedules />);
    const s = await screen.findByLabelText('Schedule community');
    const text = s.textContent ?? '';
    for (const part of ['Community', 'community', '10:00', "Lily's clock, America/Los_Angeles", 'template influencer-day', 'project community', 'held for quiet hours']) expect(text).toContain(part);
    expect(text).not.toMatch(/plugin|influencer\.pass/);
    expect(screen.getByLabelText('Schedule evening').textContent).toContain("the house's clock, America/Los_Angeles");
  });

  it("A58: a template that cannot resolve every holder is refused naming the step; the sheet says each task ends when the next one opens, and names the template's open roles", async () => {
    mount(<TemplateSchedules />, { setTemplateSchedule: fail(422, "doc-to-pr's step 2.1 (decision-transfer) resolves to nobody: name its builder on the schedule.") });
    fireEvent.click(await screen.findByRole('button', { name: 'Add a schedule' }));
    const form = screen.getByRole('form', { name: 'Add a schedule' });
    expect(within(form).getByText(ENDS_LINE)).toBeTruthy();
    fireEvent.change(within(form).getByLabelText('Label'), { target: { value: 'Daily build' } });
    fireEvent.change(within(form).getByLabelText('Time'), { target: { value: '09:00' } });
    fireEvent.change(within(form).getByLabelText('Template'), { target: { value: 'doc-to-pr' } });
    fireEvent.change(within(form).getByLabelText('Project'), { target: { value: 'oneiroi' } });
    expect(within(form).getByLabelText("Holder: the owner's attached coder")).toBeTruthy();
    fireEvent.click(within(form).getByRole('button', { name: 'Save' }));
    expect(await within(form).findByText(/doc-to-pr's step 2\.1 \(decision-transfer\) resolves to nobody/)).toBeTruthy();
  });

  it("saves the holder named for an open role, holds only on a resident's clock, and never a plugin", async () => {
    const setTemplateSchedule = vi.fn((_key: string, _body: unknown) => ({ ok: true as const }));
    mount(<TemplateSchedules />, { setTemplateSchedule });
    fireEvent.click(await screen.findByRole('button', { name: 'Add a schedule' }));
    const form = screen.getByRole('form', { name: 'Add a schedule' });
    fireEvent.change(within(form).getByLabelText('Label'), { target: { value: 'Daily build' } });
    fireEvent.change(within(form).getByLabelText('Time'), { target: { value: '09:00' } });
    fireEvent.change(within(form).getByLabelText('Template'), { target: { value: 'doc-to-pr' } });
    fireEvent.change(within(form).getByLabelText('Project'), { target: { value: 'oneiroi' } });
    expect(within(form).queryByLabelText(/Hold through her quiet hours/)).toBeNull();
    fireEvent.change(within(form).getByLabelText("Holder: the owner's attached coder"), { target: { value: 'coder:r1' } });
    fireEvent.click(within(form).getByRole('button', { name: 'Save' }));
    await waitFor(() =>
      expect(setTemplateSchedule).toHaveBeenCalledWith('daily-build', expect.objectContaining({
        label: 'Daily build',
        time: '09:00',
        clock: { kind: 'household' },
        template: 'doc-to-pr',
        project: 'oneiroi',
        holders: { builder: 'coder:r1' },
        holds: { quiet_hours: false, digest: false },
      })),
    );
    // No plugin anywhere in what it sends (A56).
    expect(JSON.stringify(setTemplateSchedule.mock.calls[0][1])).not.toMatch(/plugin/);
  });

  it("advises a time clear of midnight for a template with an influencer pass (xenia#30), and offers the holds on her clock", async () => {
    mount(<TemplateSchedules />);
    const s = await screen.findByLabelText('Schedule community');
    fireEvent.click(within(s).getByRole('button', { name: 'Change' }));
    const form = within(s).getByRole('form', { name: 'Change Community' });
    expect(within(form).getByText(/influencer-day draws an influencer pass, whose day is the day it draws: set a time well clear of midnight\./)).toBeTruthy();
    expect(within(form).getByLabelText<HTMLInputElement>(/Hold through her quiet hours/).checked).toBe(true);
  });

  it("A86 (through the schedule): the sheet offers each resident's own words on a step held by each resident, reads back what it gave, and sends a blank one as not given", async () => {
    const setTemplateSchedule = vi.fn((_key: string, _body: unknown) => ({ ok: true as const }));
    mount(<TemplateSchedules />, { setTemplateSchedule });
    const s = await screen.findByLabelText('Schedule evening');
    expect(s.textContent).toContain('2.1/resident:r1 words: How did the call go?');
    fireEvent.click(within(s).getByRole('button', { name: 'Change' }));
    const form = within(s).getByRole('form', { name: 'Change Evening' });
    const lily = await within(form).findByLabelText<HTMLInputElement>("Setting 2.1 Check in · Lily's words");
    expect(lily.value).toBe('How did the call go?');
    fireEvent.change(within(form).getByLabelText("Setting 2.1 Check in · Scarlett's parts"), { target: { value: 'dates, digest' } });
    fireEvent.change(lily, { target: { value: '' } });
    fireEvent.click(within(form).getByRole('button', { name: 'Save' }));
    await waitFor(() => expect(setTemplateSchedule).toHaveBeenCalled());
    const body = setTemplateSchedule.mock.calls[0][1] as { settings: unknown };
    expect(body.settings).toEqual([{ step: '2.1/resident:r2', key: 'parts', value: ['dates', 'digest'] }]);
  });

  it('reads the settings a step declares by its plugin, else by its verb', () => {
    const plugins = [{ key: 'checkin', version: 1, builtin: false, state: 'enabled' as const, needs: [], asks: [], enabled: null, activities: [{ key: 'checkin.reply@1', verbs: ['checkin-reply'], holders: ['resident'], gated: false, settings: [{ key: 'words', kind: 'string', bound: 4000, witness_only: true }] }] }];
    expect(declaredFor({ type: 'checkin-reply' }, plugins).map((d) => d.key)).toEqual(['words']);
    expect(declaredFor({ type: 'draft', plugin: 'checkin.reply@1' }, plugins).map((d) => d.key)).toEqual(['words']);
    expect(declaredFor({ type: 'draft' }, plugins)).toEqual([]);
    expect(settingsBody([{ step: '1.1', key: 'n', kind: 'integer', bound: null, witness_only: false, label: 'n' }], { '1.1#n': '3' })).toEqual([{ step: '1.1', key: 'n', value: 3 }]);
  });

  it("is a witness's: a resident sees none of it", async () => {
    mount(<TemplateSchedules />, { queue: { ...pluggedOverview, me: 'resident:r1' } });
    await new Promise((r) => setTimeout(r, 10));
    expect(screen.queryByLabelText('Schedules')).toBeNull();
  });

  it("reads a template's open roles: a role with no member named, never each resident's", () => {
    expect(openRoles([[{ type: 'draft', role: 'author' }], [{ type: 'review', assignee: 'witness:a1' }], [{ type: 'reply', role: 'each-resident' }]])).toEqual(['author']);
  });
});

