import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { installApi, fail, type ApiMocks } from '../../stories/mockApi';
import { Routed } from '../state/Routed';
import { SubjectContext, type Subject } from '../state/resident';
import { TemplateSchedules } from './Schedules';
import { ENDS_LINE, openRoles } from './scheduleText';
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
      expect(setTemplateSchedule).toHaveBeenCalledWith('daily-build', {
        label: 'Daily build',
        time: '09:00',
        clock: { kind: 'household' },
        template: 'doc-to-pr',
        project: 'oneiroi',
        holders: { builder: 'coder:r1' },
        settings: [],
        holds: { quiet_hours: false, digest: false },
      }),
    );
  });

  it("advises a time clear of midnight for a template with an influencer pass (xenia#30), and offers the holds on her clock", async () => {
    mount(<TemplateSchedules />);
    const s = await screen.findByLabelText('Schedule community');
    fireEvent.click(within(s).getByRole('button', { name: 'Change' }));
    const form = within(s).getByRole('form', { name: 'Change Community' });
    expect(within(form).getByText(/influencer-day draws an influencer pass, whose day is the day it draws: set a time well clear of midnight\./)).toBeTruthy();
    expect(within(form).getByLabelText<HTMLInputElement>(/Hold through her quiet hours/).checked).toBe(true);
  });

  it("is a witness's: a resident sees none of it", async () => {
    mount(<TemplateSchedules />, { queue: { ...pluggedOverview, me: 'resident:r1' } });
    await new Promise((r) => setTimeout(r, 10));
    expect(screen.queryByLabelText('Schedules')).toBeNull();
  });

  it("reads a template's open roles: a role with no member named, never each resident's", () => {
    expect(openRoles([[{ type: 'draft', role: 'author' }], [{ type: 'review', assignee: 'witness:a1' }], [{ type: 'reply', each_resident: true, role: 'peer' }]])).toEqual(['author']);
  });
});

