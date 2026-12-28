import { render, screen } from '@testing-library/react';
import { expect, it, vi } from 'vitest';
import { cleanup, fireEvent, within } from '@testing-library/react';
import { afterEach } from 'vitest';
import { GoalsList, NounPage } from './Nouns';

// Each part shows its domain (kumbukumbu/memory#9).
it("shows each part's domain on a goal's page", () => {
  const doc = { noun: 'noun/9', name: 'Harbor', sides: ['noun/9'], kind: 'project', retired: false, full: true, aliases: [], summary: null, history_label: 'The history as this reading reaches it', history: [], backlinks: [],
    statement: [
      { id: 'statement/1', statement: 'statement/1', op: 'state', part: 'what', actor: 'witness:a', recorded: '2026-12-01', text: 'A boat shed.', labels: [{ kind: 'common_room' }] },
      { id: 'statement/2', statement: 'statement/2', op: 'state', part: 'why', actor: 'witness:a', recorded: '2026-12-01', text: 'So I stay sober.', labels: [{ domain: 'recovery', person: 'account:a' }] },
    ],
    candidates: [{ id: 'candidate/1', op: 'candidate', actor: 'resident:r', recorded: '2026-12-02', text: 'I owe my brother.', state: 'live', label: 'Quoted from his words, not confirmed by him', source: 'transcript/s/t', labels: [{ domain: 'secrets', person: 'account:a' }] }],
    observations: [{ id: 'observation/1', actor: 'resident:r', op: 'observe', observed: '2026-12-03', recorded: '2026-12-03', text: 'Wicks from the coast', labels: [{ kind: 'common_room' }] }] };
  render(<NounPage doc={doc} docs={[doc]} open={vi.fn()} act={vi.fn()} />);
  expect(screen.getByText(/What it is · his · 2026-12-01 · common room/)).toBeTruthy();
  expect(screen.getByText(/Why it matters · his · 2026-12-01 · recovery/)).toBeTruthy();
  expect(screen.getByText(/not confirmed by him · 2026-12-02 · secrets/)).toBeTruthy();
  expect(screen.getByText(/2026-12-03 · resident:r · common room/)).toBeTruthy();
});

it("shows each part's domain read-only too", () => {
  const doc = { noun: 'noun/9', name: 'Harbor', sides: ['noun/9'], kind: 'project', retired: false, full: true, aliases: [], summary: null, history_label: 'h', history: [], backlinks: [], observations: [],
    statement: [{ id: 'statement/2', statement: 'statement/2', op: 'state', part: 'why', actor: 'witness:a', recorded: '2026-12-01', text: 'So I stay sober.', labels: [{ domain: 'recovery', person: 'account:a' }] }] };
  render(<NounPage doc={doc} docs={[doc]} open={vi.fn()} />);
  expect(screen.getByText(/his statement · 2026-12-01 · recovery/)).toBeTruthy();
});


afterEach(cleanup);

// The 64.10 review's third round: his framing's domain is shown, and the two forms
// that write new words say where they go before he saves (kumbukumbu/memory#9).
const framing = (id: string, statement: string, state: string, text: string, labels: { kind?: string; domain?: string; person?: string }[]) =>
  ({ id, statement, op: 'framing', actor: 'witness:a', recorded: '2026-12-01', text, state, labels });

it("shows a framing part's domain from the labels his narrowing left it", () => {
  const goals = { cut_over: true, migrated: null, list: [{ framing: 'framing/1' }, { framing: 'framing/2' }],
    framing: [framing('framing/1', 'framing/1', 'current', 'Family first.', [{ domain: 'recovery', person: 'account:a' }]),
      framing('framing/2', 'framing/2', 'current', 'Then the sea.', [{ kind: 'common_room' }])] };
  render(<GoalsList goals={goals} docs={[]} act={vi.fn()} busy={false} />);
  expect(within(document.getElementById('framing/1')!).getByText('Framing · his · recovery')).toBeTruthy();
  expect(within(document.getElementById('framing/2')!).getByText('Framing · his · common room')).toBeTruthy();
});

it('starts a goal preset to the common room, and sends the domain he names', () => {
  const act = vi.fn();
  render(<GoalsList goals={{ cut_over: true, migrated: null, list: [], framing: [] }} docs={[]} act={act} busy={false} domains={['recovery', 'secrets']} />);
  fireEvent.click(screen.getByText('Start a goal or project'));
  const choice = screen.getByLabelText('Its domain, name and first part') as HTMLSelectElement;
  expect(choice.value).toBe('common_room');
  expect([...choice.options].map(o => o.value)).toEqual(['common_room', 'recovery', 'secrets']);
  fireEvent.change(screen.getByLabelText('Name'), { target: { value: 'Stay sober' } });
  fireEvent.change(screen.getByLabelText('Its words'), { target: { value: 'For the kids.' } });
  fireEvent.change(choice, { target: { value: 'recovery' } });
  fireEvent.click(screen.getByText('Start'));
  expect(act).toHaveBeenCalledWith({ op: 'create', name: 'Stay sober', kind: 'goal', part: 'what', text: 'For the kids.', domain: 'recovery' });
});

it("rewrites a candidate preset to its own domain and person", async () => {
  const act = vi.fn();
  const doc = { noun: 'noun/9', name: 'Harbor', sides: ['noun/9'], kind: 'project', retired: false, full: true, aliases: [], summary: null, history_label: 'h', history: [], backlinks: [], observations: [], statement: [],
    candidates: [{ id: 'candidate/1', op: 'candidate', actor: 'resident:r', recorded: '2026-12-02', text: 'I owe my brother.', state: 'live', label: 'Quoted', source: 'transcript/s/t', labels: [{ domain: 'secrets', person: 'account:b' }] }] };
  render(<NounPage doc={doc} docs={[doc]} open={vi.fn()} act={act} domains={['recovery']} />);
  fireEvent.click(screen.getByText('Rewrite'));
  const choice = screen.getByLabelText('Its domain') as HTMLSelectElement;
  expect(choice.value).toBe('secrets');
  expect([...choice.options].map(o => o.value)).toEqual(['common_room', 'secrets', 'recovery']);
  fireEvent.change(screen.getByLabelText('Rewrite'), { target: { value: 'I owe my brother money.' } });
  fireEvent.click(screen.getByText('Save'));
  expect(act).toHaveBeenCalledWith({ op: 'rewrite', noun: 'noun/9', part: 'candidate/1', text: 'I owe my brother money.', statement_part: 'what', domain: 'secrets', person: 'account:b' });
  // Another domain he picks is his own: no person carried from the candidate.
  fireEvent.click(await screen.findByText('Rewrite'));
  fireEvent.change(screen.getByLabelText('Its domain'), { target: { value: 'recovery' } });
  fireEvent.click(screen.getByText('Save'));
  expect(act).toHaveBeenLastCalledWith({ op: 'rewrite', noun: 'noun/9', part: 'candidate/1', text: 'I owe my brother.', statement_part: 'what', domain: 'recovery' });
});

it('rewrites a common-room candidate preset to the common room', () => {
  const act = vi.fn();
  const doc = { noun: 'noun/9', name: 'Harbor', sides: ['noun/9'], kind: 'project', retired: false, full: true, aliases: [], summary: null, history_label: 'h', history: [], backlinks: [], observations: [], statement: [],
    candidates: [{ id: 'candidate/1', op: 'candidate', actor: 'resident:r', recorded: '2026-12-02', text: 'A roof first.', state: 'live', label: 'Quoted', source: 'transcript/s/t', labels: [{ kind: 'common_room' }] }] };
  render(<NounPage doc={doc} docs={[doc]} open={vi.fn()} act={act} />);
  fireEvent.click(screen.getByText('Rewrite'));
  fireEvent.click(screen.getByText('Save'));
  expect(act).toHaveBeenCalledWith({ op: 'rewrite', noun: 'noun/9', part: 'candidate/1', text: 'A roof first.', statement_part: 'what', domain: 'common_room' });
});

it('lets him take a withdrawn framing part off his list', () => {
  const act = vi.fn();
  const list = [{ framing: 'framing/0' }, { noun: 'noun/1', heading: '## Lantern\n\n', name: 'Lantern', tail: '' }];
  const goals = { cut_over: true, migrated: null, list, framing: [framing('framing/0', 'framing/0', 'past', 'Withdrawn line.', [{ kind: 'common_room' }])] };
  render(<GoalsList goals={goals} docs={[]} act={act} busy={false} />);
  expect(screen.getByText('Framing · withdrawn')).toBeTruthy();
  fireEvent.click(screen.getAllByText('Take off the list')[0]);
  expect(act).toHaveBeenCalledWith({ op: 'list', entries: [list[1]] });
});
