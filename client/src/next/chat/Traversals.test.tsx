import { turnLearning } from './evidenceData';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api, RequestFailed } from '../../api/client';
import type { Injection, TraversalRun } from '../../api/types';
import { TraversalRunView } from './Traversals';
import { cutLine, routeLine } from './traversalLines';
import { TurnTools } from './TurnTools';
import { indexRun, indexSplatRun, refusedRun, splatRun, toolRun, traversals } from './traversalData';

// screen:next-chat "On her replies" (kumbukumbu#155, brain#178): the index
// part carries its traversal run, why each line came, and each traversal
// she ran in the turn reads back there, as the server projected it for
// the witness (kumbukumbu#152). The client renders the record as given.

const given: Injection[] = [
  { chars: 10, cites: ['lily:root/SOUL.md'], digest: null, reason_missing: null, status: 'stored', label: 'SOUL.md', tokens: 2140, reason: 'Always given.', position: 1, text: 'Who she is.' },
  { chars: 31, cites: ['lily:bookmark/3'], digest: null, reason_missing: null, status: 'stored', label: 'index', tokens: 380, reason: 'Ranked against the turn.', position: 2, text: '#3 The morning the river froze.' },
];

function open() {
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  render(
    <QueryClientProvider client={queries}>
      <TurnTools residentId="r1" sessionKey="main-1" turnRef="t-2" residentName="Lily" />
    </QueryClientProvider>,
  );
  fireEvent.click(screen.getByRole('button', { name: 'What she was given' }));
}

describe('traversal runs under "What she was given"', () => {
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it('28 · reads recorded paths, budgets, use citations and changes on demand', async () => {
    vi.spyOn(api, 'injections').mockResolvedValue(given);
    vi.spyOn(api, 'traversals').mockResolvedValue(traversals);
    const read = vi.spyOn(api, 'turnLearning').mockResolvedValue(turnLearning);
    open();
    expect(read).not.toHaveBeenCalled();
    fireEvent.click(screen.getByText('Memory evidence'));
    expect(await screen.findByText(/Feedback · A list · live/)).toBeTruthy();
    expect(read).toHaveBeenCalledWith('r1', 't-2');
    expect(screen.getByText(/commitment.*carried/)).toBeTruthy();
    fireEvent.click(screen.getByText(/journal.*considered · returned · read · used/));
    expect(screen.getAllByText(/Revision 4 · Unpinned · Deduplicated/).length).toBeGreaterThan(0);
    expect(screen.getAllByText(/124 of 1500 estimated tokens · 8 line limit/).length).toBeGreaterThan(0);
    expect(screen.getAllByText(/snapshot\/9 · Historical pin 1bc8 · Anchor section-1/).length).toBeGreaterThan(0);
    expect(screen.getAllByText(/cited · empty path/).length).toBeGreaterThan(0);
    expect(screen.getAllByText(/bookmark\/1 → learned → journal/).length).toBeGreaterThan(0);
    expect(screen.getByText(/via reply/)).toBeTruthy();
    expect(screen.getAllByText(/via feedback/)).toHaveLength(2);
    expect(screen.getByText(/Use citation · journal.*feedback and output/)).toBeTruthy();
    expect(screen.getByText(/tick · 0.2 → 0.18/)).toBeTruthy();
    expect(screen.getByText(/co-use · none → 0.1/)).toBeTruthy();
  });

  it('37 · drops stale evidence when a new read is denied', async () => {
    vi.spyOn(api, 'injections').mockResolvedValue(given);
    vi.spyOn(api, 'traversals').mockResolvedValue(traversals);
    vi.spyOn(api, 'turnLearning').mockResolvedValueOnce(turnLearning).mockRejectedValue(new RequestFailed(404, null));
    open();
    const toggle = screen.getByText('Memory evidence');
    fireEvent.click(toggle);
    expect(await screen.findByText(/tick · 0.2 → 0.18/)).toBeTruthy();
    fireEvent.click(toggle);
    await waitFor(() => expect(screen.queryByText(/tick ·/)).toBeNull());
    fireEvent.click(toggle);
    expect(await screen.findByText('No learning record you can read for this turn.')).toBeTruthy();
    expect(screen.queryByText(/tick ·/)).toBeNull();
  });

  it('shows the saved citation routes under the displayed cited memories section', async () => {
    const citedMemories = { ...given[1], label: 'cited_memories', position: 3, text: '#3 The morning the river froze. (cited by #7)' };
    const citationRun: TraversalRun = {
      ...indexRun,
      id: 'citation-run',
      origin: 'citation_arrivals',
      expression: 'Authored citations from the bookmark index and random draw',
      hops: [{ hop: 1, term: 'Authored citations', items: [indexRun.hops[0].items[0]] }],
    };
    vi.spyOn(api, 'injections').mockResolvedValue([...given, citedMemories]);
    vi.spyOn(api, 'traversals').mockResolvedValue({ runs: [citationRun] });

    open();
    const cited = await screen.findByText(/^Cited memories ·/);
    expect(cited.closest('details')?.textContent).toContain(citedMemories.text);
    expect(cited.closest('details')?.textContent).toContain('Citation routes');
    expect(cited.closest('details')?.textContent).toContain(citationRun.expression);
  });

  it('reads the runs only when it opens, beside the context, for that turn', async () => {
    vi.spyOn(api, 'injections').mockResolvedValue(given);
    const read = vi.spyOn(api, 'traversals').mockResolvedValue(traversals);
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queries}>
        <TurnTools residentId="r1" sessionKey="main-1" turnRef="t-2" residentName="Lily" />
      </QueryClientProvider>,
    );
    expect(read).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole('button', { name: 'What she was given' }));
    await waitFor(() => expect(read).toHaveBeenCalledWith('r1', 't-2'));
    expect(read).toHaveBeenCalledTimes(1);
  });

  it("puts the index's run inside the index part, and hers below it", async () => {
    vi.spyOn(api, 'injections').mockResolvedValue(given);
    vi.spyOn(api, 'traversals').mockResolvedValue(traversals);
    open();
    const why = await screen.findByText('Why each line came');
    // The index's run rides the index part's own details.
    expect(why.closest('details')?.parentElement?.closest('details')?.textContent).toContain('index · 380 tokens');
    expect(screen.getByText(indexRun.expression)).toBeTruthy();
    // Hers are listed once each, below the parts.
    expect(screen.getByText('Traversals she ran')).toBeTruthy();
    expect(screen.getAllByText(/^Her traversal/)).toHaveLength(2);
    expect(screen.queryByText(/^The index's run/)).toBeNull();
  });

  it('shows each item as given: its rating, route, route count and the routes shown', async () => {
    vi.spyOn(api, 'injections').mockResolvedValue(given);
    vi.spyOn(api, 'traversals').mockResolvedValue(traversals);
    open();
    await screen.findByText('Why each line came');
    expect(screen.getByText('lily:bookmark/3 · rated 0.82')).toBeTruthy();
    expect(screen.getByText('The morning the river froze.')).toBeTruthy();
    expect(screen.getByText(/Why: lily:bookmark\/12 → learned \(0.62\) → lily:bookmark\/3 · 1 of 2 routes/)).toBeTruthy();
    expect(screen.getByText('Also: lily:bookmark/7 → co-cited by lily:doc/notes (0.2) → lily:bookmark/3')).toBeTruthy();
    // The server's tallies, never recounted from the items.
    expect(screen.getByText('reached 4 · filtered 1 · revisits 1')).toBeTruthy();
  });

  it("marks a private bookmark without its words (kumbukumbu#62)", async () => {
    vi.spyOn(api, 'injections').mockResolvedValue(given);
    vi.spyOn(api, 'traversals').mockResolvedValue(traversals);
    open();
    await screen.findByText('Why each line came');
    expect(screen.getByText('lily:bookmark/40 · rated 0.31')).toBeTruthy();
    expect(screen.getByText(/From a private session she has not shared/)).toBeTruthy();
  });

  it('names a cut, the documents, its notices, and a refusal', async () => {
    vi.spyOn(api, 'injections').mockResolvedValue(given);
    vi.spyOn(api, 'traversals').mockResolvedValue(traversals);
    open();
    await screen.findByText('Traversals she ran');
    expect(screen.getByText('Hop 1: the fan-out held back 3 from lily:bookmark/3.')).toBeTruthy();
    expect(screen.getByText('Documents delivered: lily:doc/river')).toBeTruthy();
    expect(screen.getByText(toolRun.notices[0])).toBeTruthy();
    expect(screen.getByText('Nothing reached here.')).toBeTruthy();
    expect(screen.getByText('Refused before it ran: unknown key `depth`')).toBeTruthy();
    expect(screen.getByText(/Her traversal · .* · refused/)).toBeTruthy();
  });

  it('says so when the turn has no runs', async () => {
    vi.spyOn(api, 'injections').mockResolvedValue(given);
    vi.spyOn(api, 'traversals').mockResolvedValue({ runs: [] });
    open();
    expect(await screen.findByText('No traversal run is recorded on this turn.')).toBeTruthy();
    expect(screen.queryByText('Why each line came')).toBeNull();
    expect(screen.queryByText('Traversals she ran')).toBeNull();
  });

  it('says she ran none of her own when only the index ran', async () => {
    vi.spyOn(api, 'injections').mockResolvedValue(given);
    vi.spyOn(api, 'traversals').mockResolvedValue({ runs: [indexRun] });
    open();
    expect(await screen.findByText('She ran no traversal of her own this turn.')).toBeTruthy();
    expect(screen.getByText('Why each line came')).toBeTruthy();
  });

  it("lists the index's run with the rest when no index part carries it", async () => {
    vi.spyOn(api, 'injections').mockResolvedValue([given[0]]);
    vi.spyOn(api, 'traversals').mockResolvedValue({ runs: [indexRun] });
    open();
    expect(await screen.findByText(/^The index's run/)).toBeTruthy();
    expect(screen.queryByText('Why each line came')).toBeNull();
  });

  it('says why the runs could not be read, and still shows the context', async () => {
    vi.spyOn(api, 'injections').mockResolvedValue(given);
    vi.spyOn(api, 'traversals').mockRejectedValue(new RequestFailed(500, { kind: 'x', meaning: 'The runs could not be read.', request_id: 'r' }));
    open();
    expect(await screen.findByText('The runs could not be read.')).toBeTruthy();
    expect(screen.getByText('index · 380 tokens')).toBeTruthy();
  });

  it('shows that it is reading while the runs are on their way', async () => {
    vi.spyOn(api, 'injections').mockResolvedValue(given);
    vi.spyOn(api, 'traversals').mockReturnValue(new Promise(() => undefined));
    open();
    expect(await screen.findByText('Reading her traversals…')).toBeTruthy();
  });
});

describe('the lines a run reads as', () => {
  it('spells a route from its start through each step', () => {
    expect(routeLine(toolRun.hops[0].items[0].route)).toBe('lily:bookmark/3 → spans (0) → lily:transcript/main-1/t-1');
  });

  it('names each kind of cut', () => {
    expect(cutLine({ kind: 'results', hop: 2, held_back: 5, source: null })).toBe('Hop 2: results= held back 5.');
    expect(cutLine({ kind: 'total', hop: 1, held_back: 1, source: null })).toBe("Hop 1: the run's total held back 1.");
  });

  it('shows a start item with no rating as its citation alone', () => {
    const start = { ...toolRun.hops[0].items[0], citation: 'lily:bookmark/3', rating: null, route: { start: 'lily:bookmark/3', steps: [] } };
    render(<TraversalRunView run={{ ...toolRun, hops: [{ hop: 1, term: 'lily:bookmark/3', items: [start] }] }} />);
    expect(screen.getByText('lily:bookmark/3')).toBeTruthy();
    expect(screen.queryByText(/rated/)).toBeNull();
    expect(screen.getByText('Why: a start (lily:bookmark/3)')).toBeTruthy();
    cleanup();
  });

  it("a tool splat shows its expression, that it is hers, its audience and the withheld line as given (kumbukumbu/traversal#6)", () => {
    render(<TraversalRunView run={splatRun} />);
    expect(screen.getByText(splatRun.expression)).toBeTruthy();
    expect(screen.getByText('Her expression · for household')).toBeTruthy();
    expect(screen.getByText('Withheld: lily:bookmark/40 (duet; dec-7)')).toBeTruthy();
    // The withheld record is named in that line alone: no item, route or rating.
    expect(screen.queryByText(/lily:bookmark\/40 · rated/)).toBeNull();
    cleanup();
  });

  it("default context's splat is the platform's, names no audience and no withheld line when none was withheld", () => {
    render(<TraversalRunView run={indexSplatRun} />);
    expect(screen.getByText("The platform's expression")).toBeTruthy();
    expect(screen.queryByText(/ · for /)).toBeNull();
    expect(screen.queryByText(/^Withheld:/)).toBeNull();
    cleanup();
  });

  it('a run that is no splat shows no whose line', () => {
    render(<TraversalRunView run={toolRun} />);
    expect(screen.queryByText(/expression$/)).toBeNull();
    cleanup();
  });

  it('a refused run shows its reason and no hops or tallies', () => {
    render(<TraversalRunView run={refusedRun} />);
    expect(screen.getByText('Refused before it ran: unknown key `depth`')).toBeTruthy();
    expect(screen.queryByText(/^Hop /)).toBeNull();
    expect(screen.queryByText(/^reached /)).toBeNull();
    cleanup();
  });
});
