import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api, type HouseDoc } from '../../api/client';
import type { DocumentContext, QueueActivity, QueueCard, ReviewBinding, ReviewEntry } from '../../api/types';
import { Backlog } from './Backlog';
import { unpinned } from './queueText';
import { can, overview, resolveTaskPage, witnessTaskActions } from './storyData';
import { ActivityPage } from './TaskPage';
import { HouseWork } from './Work';
import { workHref, workPath } from './workRoutes';

// React Aria reads meta tags via CSS.escape, missing from jsdom.
globalThis.CSS ??= { escape: (s: string) => s } as unknown as typeof CSS;

// client#184: Review › on the activity page and Review → on the card each
// open the document screen bound to that activity. Opened unbound, the
// screen took the first review open for her on the artifact, so acting
// on a second review of one document or pull request decided the first.

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  localStorage.clear();
  window.history.replaceState(null, '', '#');
});

const me = overview.me;
const REV = 'abc1234def0000000000000000000000000000ab';

type Kind = 'house' | 'pr' | 'pr-address' | 'page';
const ARTIFACT: Record<Kind, string> = {
  house: 'house/rook:doc/plans/week.md',
  pr: 'github/o/r:pr/321',
  'pr-address': 'https://github.com/o/r/pull/321',
  page: 'https://example.com/essays/rivers?draft=2#part-2',
};
const ownPage = (k: Kind) => k !== 'house';

const card = (act: string, artifact: string) =>
  ({ act, task: 1, layer: 0, name: `Review ${act}`, type: 'review', assignee: me, status: 'pending', view: 'ready', gated: false, artifact, destination: null, action: null, optional: false, throwback: null, task_waits: [], explanation: null, taken_at: null, reason: null, pin: null, approved_pin: null, note: null, waived_by: null, awaiting_merge: false }) as unknown as QueueCard;

const binding = (act: string, k: Kind): ReviewBinding => ({
  activity: act,
  hold: null,
  revision: REV,
  readable: !ownPage(k),
  unreadable: ownPage(k) ? `${ARTIFACT[k]} is not read on the document screen: open it on its own page` : null,
  own_page: ownPage(k),
  authorizes: { kind: 'none', gated: [], words: `Approving ${act} authorizes no gated activity` },
  state: null,
  controls: { approve: null, changes: null, declined: null, waive: null, unwaive: { kind: 'not_waived', words: `${act} is not waived` } },
});

/** The server: a read naming one of the reviews answers it alone (sunna/queue#3); a read naming none, the first open one (sunna#110). */
function serve(k: Kind, acts: string[]) {
  const artifact = ARTIFACT[k];
  const asked = vi.spyOn(api, 'documentContext').mockImplementation(async (citation: string, review?: string | null) => {
    const ours = unpinned(citation) === artifact;
    const named = review ? acts.find((a) => a === review) : acts[0];
    const r = ours && named ? card(named, artifact) : null;
    return { citation: unpinned(citation), resident_id: null, mine: null, house: null, threads: [], tasks: [], review: r, revision: r ? REV : null, binding: review && r ? binding(review, k) : null, returns: null, merge: null } as unknown as DocumentContext;
  });
  vi.spyOn(api, 'householdRead').mockImplementation(async (path: string, at?: string | null) => ({ path, title: 'Week', content: 'The words.', commit: at ?? REV, head: REV }) as HouseDoc);
  vi.spyOn(api, 'queue').mockResolvedValue(overview);
  vi.spyOn(api, 'me').mockResolvedValue({ account_id: 'a1' } as Awaited<ReturnType<typeof api.me>>);
  const layer = acts.map((act) => ({ ...resolveTaskPage.layers[0][0], act_id: act, type: 'review', name: `Review ${act}`, assignee: me, view: 'ready', status: 'pending', artifact, action: null, awaiting_merge: false, approved_pin: null, waived_by: null }) as QueueActivity);
  const decisions = [can('approve'), can('changes', { needs: ['note', 'return_to'] }), can('declined', { needs: ['note', 'return_to'] }), can('waive')];
  vi.spyOn(api, 'queueTask').mockResolvedValue({
    ...resolveTaskPage,
    layers: [layer],
    questions: [],
    actions: { task: witnessTaskActions(), steps: Object.fromEntries(acts.map((act) => [act, decisions])), questions: {} },
  });
  const move = vi.spyOn(api, 'queueMove').mockResolvedValue({ ok: true });
  return { asked, move };
}

const client = () => new QueryClient({ defaultOptions: { queries: { retry: false } } });

/** The activity page's Review › for `act`: the address it navigates to. */
async function reviewIt(act: string): Promise<string> {
  render(
    <QueryClientProvider client={client()}>
      <ActivityPage number={1} actId={act} names={{ [me]: 'you' }} overview={overview} />
    </QueryClientProvider>,
  );
  fireEvent.click(await screen.findByRole('link', { name: 'Review ›' }));
  const at = window.location.hash;
  cleanup();
  return at;
}

/** The backlog card's Review button for `act`, the only review hers to submit now: its address. */
async function cardHref(k: Kind, act: string): Promise<string> {
  const entry = { task: 1, act, name: `Review ${act}`, layer: 0, position: 0, artifact: ARTIFACT[k], slot: null, revision: REV, readable: !ownPage(k), unreadable: null, own_page: ownPage(k), authorizes: null, state: null, controls: null, hold: null, opens: { kind: ownPage(k) ? 'activity' : 'document', url: null }, submittable: true } as unknown as ReviewEntry;
  vi.spyOn(api, 'queueReviewEntries').mockResolvedValue({ entries: [entry] } as Awaited<ReturnType<typeof api.queueReviewEntries>>);
  vi.spyOn(api, 'queueBacklog').mockResolvedValue({ revision: '', entries: [{ kind: 'task', number: 1, open: true, top: true }], finished: [] } as Awaited<ReturnType<typeof api.queueBacklog>>);
  render(
    <QueryClientProvider client={client()}>
      <Backlog overview={overview} names={{ [me]: 'you' }} cards={[]} />
    </QueryClientProvider>,
  );
  const href = (await screen.findByRole('link', { name: new RegExp(`^Review ${act.replace('.', '\\.')}`) })).getAttribute('href') ?? '';
  cleanup();
  return href;
}

/** Work as the app renders the address the window holds: the controls shown are `act`'s alone, and approving decides it alone. */
async function decidesOnly(move: ReturnType<typeof serve>['move'], act: string, others: string[]) {
  render(
    <QueryClientProvider client={client()}>
      <HouseWork />
    </QueryClientProvider>,
  );
  expect(await screen.findByText(new RegExp(`^Review ${act.replace('.', '\\.')} is yours`))).toBeTruthy();
  for (const o of others) expect(screen.queryByText(new RegExp(`^Review ${o.replace('.', '\\.')} is yours`))).toBeNull();
  expect(await screen.findByText(`Reviewing the revision at ${REV.slice(0, 7)}: an approval names it.`)).toBeTruthy();
  fireEvent.change(screen.getByLabelText('Your note'), { target: { value: 'Looks right.' } });
  const approve = screen.getByRole('button', { name: 'Approve' }) as HTMLButtonElement;
  expect(approve.disabled).toBe(false);
  fireEvent.click(approve);
  await waitFor(() => expect(move).toHaveBeenCalledTimes(1));
  expect(move).toHaveBeenCalledWith(1, act, 'decide', expect.objectContaining({ outcome: 'approved', pin: REV }));
  cleanup();
  move.mockClear();
}

/** A small seeded generator, so a failure names its case. */
function rng(seed: number) {
  let s = seed >>> 0;
  return () => {
    s = (s * 1664525 + 1013904223) >>> 0;
    return s / 2 ** 32;
  };
}

describe('client#184: Review › binds its own review', () => {
  for (const k of ['house', 'pr', 'page'] as Kind[]) {
    it(`two open reviews of one ${k === 'house' ? 'document' : k === 'pr' ? 'pull request' : 'external page'}: Review › on each opens its own controls, and approving one decides that one alone`, async () => {
      const acts = ['1.1', '1.2'];
      const { asked, move } = serve(k, acts);
      for (const act of acts) {
        const at = await reviewIt(act);
        expect(at).toBe(workHref(workPath.doc(ARTIFACT[k], act)));
        await decidesOnly(move, act, acts.filter((a) => a !== act));
      }
      // Every read named the activity it was opened for.
      expect(asked.mock.calls.every(([, review]) => review === '1.1' || review === '1.2')).toBe(true);
    });
  }

  it('over generated artifacts with several reviews each, Review › and the backlog card each open that review alone, bound to the same activity', async () => {
    const next = rng(182);
    const kinds: Kind[] = ['house', 'pr', 'pr-address', 'page'];
    const seen = new Set<Kind>();
    for (let round = 0; round < 8; round++) {
      const k = kinds[Math.floor(next() * kinds.length)];
      seen.add(k);
      const n = 2 + Math.floor(next() * 3);
      const acts = Array.from({ length: n }, (_, i) => `1.${i + 2}`);
      const act = acts[Math.floor(next() * n)];
      const { move } = serve(k, acts);
      const fromActivity = await reviewIt(act);
      const fromCard = await cardHref(k, act);
      const named = `round ${round}: ${k}, ${act} of ${acts.join(' ')}`;
      expect(fromActivity, named).toBe(workHref(workPath.doc(ARTIFACT[k], act)));
      expect(fromCard.endsWith(`?review=${act}`), named).toBe(true);
      // A review read on its own page: the card's button is targeting the same address as Review ›.
      if (ownPage(k)) expect(fromCard).toBe(fromActivity);
      for (const at of [fromActivity, fromCard]) {
        window.location.hash = at;
        await decidesOnly(move, act, acts.filter((x) => x !== act));
      }
      vi.restoreAllMocks();
    }
    expect(seen.size).toBeGreaterThanOrEqual(3);
  });
});
