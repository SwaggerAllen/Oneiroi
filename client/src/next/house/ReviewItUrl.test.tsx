import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { DocumentContext, QueueActivity, QueueCard, ReviewEntry } from '../../api/types';
import { Backlog } from './Backlog';
import { can, overview, resolveTaskPage, witnessTaskActions } from './storyData';
import { ActivityPage } from './TaskPage';
import { HouseWork } from './Work';

// React Aria reads meta tags via CSS.escape, missing from jsdom.
globalThis.CSS ??= { escape: (s: string) => s } as unknown as typeof CSS;

// client#181 with client#184: a review whose artifact is stored as an
// address (a pull request as https://github.com/…, an external page) is
// taken where it is submitted. Its activity page's Review › and the
// backlog card's Review button land on the document screen at the
// artifact whole, which shows the review's controls; the router had folded
// its `//`, so the screen read another citation, with no review there.

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  window.history.replaceState(null, '', '#');
});

const me = overview.me;
const REV = 'abc1234def0000000000000000000000000000ab';

const card = (artifact: string) => ({ act: '1.4', task: 1, layer: 0, name: 'Review the PR', type: 'review', assignee: me, status: 'pending', view: 'ready', gated: false, artifact, destination: null, action: null, optional: false, throwback: null, task_waits: [], explanation: null, taken_at: null, reason: null, pin: null, approved_pin: null, note: null, waived_by: null, awaiting_merge: false }) as unknown as QueueCard;

/** The server's document context: the review open for her only for exactly its artifact's citation. */
function serve(artifact: string) {
  // Named for 1.4 (client#184), its binding: read only on its own page, at its revision.
  const bound = (review?: string | null) => (review === '1.4' ? { activity: '1.4', hold: null, revision: REV, readable: false, unreadable: `${artifact} is not read on the document screen: open it on its own page`, own_page: true, authorizes: null, state: null, controls: null } : null);
  const asked = vi.spyOn(api, 'documentContext').mockImplementation(async (citation: string, review?: string | null) => ({ citation, resident_id: null, mine: null, house: null, threads: [], tasks: [], review: citation === artifact ? card(artifact) : null, revision: citation === artifact ? REV : null, binding: citation === artifact ? bound(review) : null, returns: null, merge: null }) as unknown as DocumentContext);
  vi.spyOn(api, 'queue').mockResolvedValue(overview);
  vi.spyOn(api, 'me').mockResolvedValue({ account_id: 'a1' } as Awaited<ReturnType<typeof api.me>>);
  const review = { ...resolveTaskPage.layers[0][0], act_id: '1.4', type: 'review', name: 'Review the PR', assignee: me, view: 'ready', status: 'pending', artifact, action: null, awaiting_merge: false, approved_pin: null, waived_by: null } as QueueActivity;
  const decisions = [can('approve'), can('changes', { needs: ['note', 'return_to'] }), can('declined', { needs: ['note', 'return_to'] }), can('waive')];
  vi.spyOn(api, 'queueTask').mockResolvedValue({
    ...resolveTaskPage,
    layers: [[review]],
    questions: [],
    actions: { task: witnessTaskActions(), steps: { [review.act_id]: decisions }, questions: {} },
  });
  return asked;
}

const client = () => new QueryClient({ defaultOptions: { queries: { retry: false } } });

/** Work as the app renders it at the address the window holds now. */
async function landed(asked: ReturnType<typeof serve>, artifact: string) {
  cleanup();
  render(
    <QueryClientProvider client={client()}>
      <HouseWork />
    </QueryClientProvider>,
  );
  // Bound to its activity (client#184), the controls open at once.
  expect(await screen.findByRole('button', { name: 'Approve' })).toBeTruthy();
  expect(screen.getByRole('button', { name: 'Ask for changes' })).toBeTruthy();
  expect(screen.getByText(`Reviewing the revision at ${REV.slice(0, 7)}: an approval names it.`)).toBeTruthy();
  expect(asked.mock.calls.every(([c, review]) => c === artifact && review === '1.4')).toBe(true);
}

const ARTIFACTS = ['https://github.com/SwaggerAllen/Oneiroi/pull/503', 'https://example.com/essays/rivers?draft=2#part-2'];

describe("a review stored as an address: Review › lands where it is submitted (client#181)", () => {
  for (const artifact of ARTIFACTS) {
    it(`the activity page's Review ›, for ${artifact}`, async () => {
      const asked = serve(artifact);
      render(
        <QueryClientProvider client={client()}>
          <ActivityPage number={1} actId="1.4" names={{ [me]: 'you' }} overview={overview} />
        </QueryClientProvider>,
      );
      fireEvent.click(await screen.findByRole('link', { name: 'Review ›' }));
      await landed(asked, artifact);
    });

    it(`the backlog card's Review button, for ${artifact}`, async () => {
      const asked = serve(artifact);
      const entry = { task: 1, act: '1.4', name: 'Review the PR', layer: 0, position: 0, artifact, slot: 'pr', revision: REV, readable: false, unreadable: null, own_page: true, authorizes: null, state: null, controls: null, hold: null, opens: { kind: 'activity', url: null }, submittable: true } as unknown as ReviewEntry;
      vi.spyOn(api, 'queueReviewEntries').mockResolvedValue({ entries: [entry] } as Awaited<ReturnType<typeof api.queueReviewEntries>>);
      vi.spyOn(api, 'queueBacklog').mockResolvedValue({ revision: '', entries: [{ kind: 'task', number: 1, open: true, top: true }], finished: [] } as Awaited<ReturnType<typeof api.queueBacklog>>);
      render(
        <QueryClientProvider client={client()}>
          <Backlog overview={overview} names={{ [me]: 'you' }} cards={[]} />
        </QueryClientProvider>,
      );
      const link = await screen.findByRole('link', { name: /^Review 1\.4/ });
      fireEvent.click(link);
      await waitFor(() => expect(window.location.hash).toBe(link.getAttribute('href')));
      await landed(asked, artifact);
    });
  }
});
