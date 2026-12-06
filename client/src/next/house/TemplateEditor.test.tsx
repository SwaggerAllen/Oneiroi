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
import { TemplateEditor } from './TemplateEditor';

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
