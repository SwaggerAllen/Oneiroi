import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { QueueOverview } from '../../api/types';
import { Routed } from '../state/Routed';
import { differsFromStarter } from './queueText';
import { queueKey, QueueSpaceContext } from './queueSpace';
import { HOUSE_SPACE } from './space';
import { overview } from './storyData';
import { TemplateActivity, TemplateEditor } from './TemplateEditor';
import { installApi } from '../../stories/mockApi';
import { housePlugins } from './storyData';
import { within } from '@testing-library/react';

afterEach(cleanup);

// The house's doc-to-pr from before sunna#150, and the starter's nine-layer shape, cut short.
const houseDocToPr = {
  name: 'doc-to-pr',
  title: 'A document to a pull request',
  defined_at: '2026-11-20T10:00:00Z',
  layers: [
    [{ name: 'Draft', type: 'draft', assignee: 'resident:r1', artifact: 'design' }],
    [{ name: 'Review', type: 'review', assignee: 'witness:a1', artifact: 'design' }],
  ],
};
const starter = {
  name: 'doc-to-pr',
  title: 'A behavior proposal, transferred, built and released',
  layers: [
    [{ name: 'Draft the behavior proposal', type: 'draft', role: 'author', artifact: 'design' }],
    [{ name: 'Promote it to the house', type: 'promote-to-house', role: 'author', artifact: 'design', destination: 'house' }],
    [{ name: 'Resident behavior review', type: 'review', role: 'peer', artifact: 'design', throwback: '1.1' }],
  ],
};
const house: QueueOverview = { ...overview, templates: [houseDocToPr, ...overview.templates], starters: [starter] };

function editing(name: string, q: QueueOverview = house) {
  const queueDefineTemplate = vi.fn(async () => ({ ok: true as const }));
  render(
    <Routed>
      <QueryClientProvider client={new QueryClient()}>
        <QueueSpaceContext.Provider value={{ space: HOUSE_SPACE, api: { ...api, queueDefineTemplate }, key: queueKey(HOUSE_SPACE), nav: () => {} }}>
          <TemplateEditor name={name} overview={q} />
        </QueueSpaceContext.Provider>
      </QueryClientProvider>
    </Routed>,
  );
  return queueDefineTemplate;
}

const resetButton = () => screen.queryByRole('button', { name: 'Reset to the starter' });

describe('reset a house template to its starter (sunna#88, #150)', () => {
  it('is offered only for a house template named as a starter', () => {
    editing('doc-to-pr');
    expect(resetButton()).toBeTruthy();
    expect(screen.getByText(/differs from the house's: it has 3 layers, the house's 2 layers/)).toBeTruthy();
    expect(screen.getByRole('list', { name: "The starter's layers" }).children).toHaveLength(3);
    cleanup();
    editing('essay');
    expect(resetButton()).toBeNull();
    cleanup();
    // The starter itself, not yet in the house, is saved rather than reset.
    editing('doc-to-pr', { ...house, templates: overview.templates });
    expect(resetButton()).toBeNull();
  });

  it('asks on the page, then defines it from the starter with no roles', async () => {
    const define = editing('doc-to-pr');
    fireEvent.click(resetButton() as HTMLElement);
    expect(screen.getByText(/replaces the house's doc-to-pr with the starter's 3 layers.*Tasks already open keep the layers they started with/)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Replace it with the starter' }));
    await waitFor(() => expect(define).toHaveBeenCalledTimes(1));
    expect(define).toHaveBeenCalledWith('doc-to-pr', 'doc-to-pr');
    expect(await screen.findByText("doc-to-pr is the platform's starter again.")).toBeTruthy();
  });

  it('sends nothing when cancelled', () => {
    const define = editing('doc-to-pr');
    fireEvent.click(resetButton() as HTMLElement);
    fireEvent.click(screen.getByRole('button', { name: 'Cancel' }));
    expect(screen.queryByRole('button', { name: 'Replace it with the starter' })).toBeNull();
    expect(define).not.toHaveBeenCalled();
  });

  it('shows a refusal on the editor line', async () => {
    const define = editing('doc-to-pr');
    define.mockRejectedValueOnce(new Error('no such starter'));
    fireEvent.click(resetButton() as HTMLElement);
    fireEvent.click(screen.getByRole('button', { name: 'Replace it with the starter' }));
    expect(await screen.findByText(/no such starter/)).toBeTruthy();
  });

  it('compares layers, not holders', () => {
    expect(differsFromStarter(houseDocToPr, starter)).toBe(true);
    const held = { layers: starter.layers.map((l) => l.map((s) => ({ ...s, role: null, assignee: 'resident:r1' }))) };
    expect(differsFromStarter(held, starter)).toBe(false);
  });
});

// A step's holder and its plugin's settings in the editor (sunna/queue#36; screen:next-house).
const houseCheckin = {
  name: 'house-checkin',
  title: "The house's check-in",
  defined_at: '2026-12-01T10:00:00Z',
  layers: [
    [{ name: 'Open the check-in thread', type: 'checkin-thread', plugin: 'checkin.thread@1' }],
    [{ name: 'Check in', type: 'checkin-reply', role: 'each-resident', artifact: 'thread' }],
  ],
};
const checkins: QueueOverview = { ...overview, templates: [houseCheckin, ...overview.templates] };

function activityOf(at: string, q: QueueOverview = checkins) {
  installApi({ activityPlugins: housePlugins });
  const queueSaveTemplate = vi.fn(async (_name: string, _title: string, _layers: unknown) => ({ ok: true as const }));
  const client = new QueryClient();
  const space = { space: HOUSE_SPACE, api: { ...api, queueSaveTemplate }, key: queueKey(HOUSE_SPACE), nav: () => {} };
  const view = render(
    <Routed>
      <QueryClientProvider client={client}>
        <QueueSpaceContext.Provider value={space}>
          <TemplateActivity name="house-checkin" at={at} overview={q} />
        </QueueSpaceContext.Provider>
      </QueryClientProvider>
    </Routed>,
  );
  const editor = () => {
    view.unmount();
    render(
      <Routed>
        <QueryClientProvider client={client}>
          <QueueSpaceContext.Provider value={space}>
            <TemplateEditor name="house-checkin" overview={q} />
          </QueueSpaceContext.Provider>
        </QueryClientProvider>
      </Routed>,
    );
  };
  return { queueSaveTemplate, editor };
}

describe("a template step's holder and settings (sunna/queue#36)", () => {
  it('queue#36: offers a member, a role or each resident as the holder, and each resident a value of her own', async () => {
    const { queueSaveTemplate, editor } = activityOf('2.1');
    const held = screen.getByLabelText<HTMLSelectElement>('Held by');
    expect(held.value).toBe('role:each-resident');
    const values = [...held.options].map((o) => o.value);
    expect(values).toEqual(expect.arrayContaining(['resident:r1', 'witness:a1', 'role:author', 'role:resident', 'role:each-resident']));
    fireEvent.change(await screen.findByLabelText('Setting words for Lily'), { target: { value: 'How did the call go?' } });
    fireEvent.change(screen.getByLabelText('Setting parts (comma separated)'), { target: { value: 'dates, digest' } });
    fireEvent.click(screen.getByRole('button', { name: 'Save' }));
    editor();
    fireEvent.click(screen.getByRole('button', { name: 'Save the template' }));
    await waitFor(() => expect(queueSaveTemplate).toHaveBeenCalled());
    const layers = queueSaveTemplate.mock.calls[0][2] as { plugin?: string; role?: string; settings?: unknown }[][];
    // Its plugin rides along; the step keeps each resident and carries her own words.
    expect(layers[0][0].plugin).toBe('checkin.thread@1');
    expect(layers[1][0]).toMatchObject({ role: 'each-resident', settings: { parts: ['dates', 'digest'], each: { 'resident:r1': { words: 'How did the call go?' } } } });
  });

  it("queue#36: a member chosen holds it; a step held by one person has no one else's values", async () => {
    activityOf('2.1');
    fireEvent.change(screen.getByLabelText('Held by'), { target: { value: 'resident:r2' } });
    expect(await screen.findByLabelText('Setting words')).toBeTruthy();
    expect(screen.queryByLabelText('Setting words for Lily')).toBeNull();
  });

  it("A85 (in the editor): a resident writing the template sees the witness's settings as his to give", async () => {
    activityOf('2.1', { ...checkins, me: 'resident:r1' });
    const words = await screen.findByLabelText<HTMLInputElement>('Setting words');
    expect(words.disabled).toBe(true);
    expect(within(screen.getByRole('region', { name: 'Its settings' })).getAllByText("The witness's to give.").length).toBeGreaterThan(0);
    expect(screen.getByLabelText<HTMLInputElement>('Setting label').disabled).toBe(false);
  });
});
