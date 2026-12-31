import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, expect, it, vi } from 'vitest';
import { EventSection, GoalsList, NounPage } from './Nouns';

afterEach(cleanup);

it('opens the projected history with cited links and no noun write controls', () => {
  const open = vi.fn();
  const doc = { noun: 'noun/1', name: 'Marta', sides: ['noun/1'], kind: 'person', retired: false, full: true, aliases: [], summary: null, history_label: 'The history as this reading reaches it', history: [], backlinks: [],
    observations: [{ id: 'observation/1', actor: 'people pass', op: 'observe', recorded: '2026-12-01', text: 'Sings in a choir', inference: true, links: ['noun/2'] }] };
  render(<NounPage doc={doc} docs={[doc]} open={open} />);
  expect(screen.getByText(/inference/)).toBeTruthy();
  expect(screen.getByText(doc.history_label)).toBeTruthy();
  fireEvent.click(screen.getByRole('button'));
  expect(open).toHaveBeenCalledWith('noun/2');
});

it('shows a placement in the history by its words, never its reason record whole', () => {
  const place = { id: 'place/1', actor: 'platform', op: 'place', recorded: '2026-12-11', reason: { words: 'tomorrow', source_time: '2026-12-09T21:00:00Z', version: 'pattern/1' } };
  const doc = { noun: 'noun/1', name: 'Thursday group', sides: ['noun/1'], kind: 'event', retired: false, full: true, aliases: [], summary: null, history_label: 'The history as this reading reaches it', history: [place], backlinks: [], observations: [] };
  render(<NounPage doc={doc} docs={[doc]} open={vi.fn()} />);
  expect(screen.getByText(/· place tomorrow/)).toBeTruthy();
});

it('shows her detach in the history as a detach, and an attachment as an attach', () => {
  const attach = { id: 'attach/1', actor: 'resident:r', op: 'attach', recorded: '2026-12-11', occurrences: ['a'] };
  const detach = { id: 'attach/2', actor: 'resident:r', op: 'attach', recorded: '2026-12-12', occurrences: [] };
  const doc = { noun: 'noun/1', name: 'Thursday group', sides: ['noun/1'], kind: 'event', retired: false, full: true, aliases: [], summary: null, history_label: 'The history as this reading reaches it', history: [attach, detach], backlinks: [], observations: [] };
  render(<NounPage doc={doc} docs={[doc]} open={vi.fn()} />);
  expect(screen.getByText(/2026-12-11 · resident:r · attach/)).toBeTruthy();
  expect(screen.getByText(/2026-12-12 · resident:r · detach/)).toBeTruthy();
});

it('shows an event as records: its pattern in words, each occurrence due with what was said in order, and no write control', () => {
  const page = {
    form: 'recurring' as const, zone: 'Europe/London', quiet: false, times: [],
    versions: [{ id: 'pattern/1', words: 'Every Thursday, at 19:00', from: '2026-11-01', to: null, superseded_by: null, in_force: true, proposed: false, inference: true }],
    occurrences: [{ citation: 'noun/1#a', time: 'Thu 2026-12-10 19:00', due: 'due', moved_from: null, not_generated_since: false, joined: null, retired: false,
      observations: [
        { id: 'observation/1', text: 'Dreading it', position: 'before' as const, how: 'explicit' as const, placement: null, set: false },
        { id: 'observation/2', text: 'Went, glad I did', position: 'after' as const, how: 'placed' as const, placement: 'place/1', set: false },
      ] }],
  };
  const { container } = render(<EventSection page={page} />);
  expect(screen.getByText(/Every Thursday, at 19:00 · from 2026-11-01 · inference/)).toBeTruthy();
  expect(screen.getByText(/Thu 2026-12-10 19:00 · due/)).toBeTruthy();
  const said = screen.getAllByText(/^(before|after) ·/).map(p => p.textContent);
  expect(said).toEqual(['before · Dreading it', 'after · Went, glad I did · placed']);
  expect(container.querySelector('button')).toBeNull();
  expect(container.textContent).not.toMatch(/happened|attended/);
});

it('says a version ended before its own start never took force, never a range running backwards', () => {
  const page = {
    form: 'one_off' as const, zone: 'Europe/London', quiet: false, times: [], occurrences: [],
    versions: [
      { id: 'pattern/1', words: 'Every Thursday, at 19:00', from: '2026-11-01', to: '2026-12-28T22:02', superseded_by: null, in_force: true, proposed: false, inference: false, never_in_force: false },
      { id: 'pattern/2', words: 'Every Tuesday, at 19:00', from: '2027-01-05', to: '2026-12-28T22:02', superseded_by: null, in_force: true, proposed: false, inference: false, never_in_force: true },
    ],
  };
  const { container } = render(<EventSection page={page} />);
  expect(screen.getByText('Every Thursday, at 19:00 · from 2026-11-01 to 2026-12-28T22:02')).toBeTruthy();
  expect(screen.getByText('Every Tuesday, at 19:00 · never in force: ended before it took force')).toBeTruthy();
  expect(container.textContent).not.toMatch(/from 2027-01-05/);
});

it('labels his statement, a quoted candidate and her observations on a goal, with his controls', () => {
  const act = vi.fn();
  const doc = { noun: 'noun/9', name: 'Lantern', sides: ['noun/9'], kind: 'project', retired: false, full: true, aliases: [], summary: null, history_label: 'The history as this reading reaches it', history: [], backlinks: [],
    statement: [{ id: 'statement/1', statement: 'statement/1', op: 'state', part: 'what', actor: 'witness:a', recorded: '2026-12-01', text: 'A lamp for the night market.' }],
    candidates: [{ id: 'candidate/1', op: 'candidate', actor: 'resident:r', recorded: '2026-12-02', text: 'Lantern needs funding.', state: 'live', label: 'Quoted from his words, not confirmed by him', source: 'transcript/s/t' }],
    observations: [{ id: 'observation/1', actor: 'resident:r', op: 'observe', recorded: '2026-12-03', text: 'Wicks from the coast' }] };
  render(<NounPage doc={doc} docs={[doc]} open={vi.fn()} act={act} />);
  expect(screen.getByText('Your statement')).toBeTruthy();
  expect(screen.getByText(/not confirmed by him/)).toBeTruthy();
  expect(screen.getByText('Her observations')).toBeTruthy();
  fireEvent.click(screen.getByText('Confirm'));
  expect(act).toHaveBeenCalledWith({ op: 'confirm', noun: 'noun/9', part: 'candidate/1' });
  fireEvent.click(screen.getByText('Withdraw'));
  expect(act).toHaveBeenCalledWith({ op: 'withdraw', noun: 'noun/9', part: 'statement/1' });
});

const base = { retired: false, full: true, aliases: [], summary: null, history_label: 'The history as this reading reaches it', history: [], backlinks: [], observations: [] };

it('signs off on the proposed side with the statement part the row carries', () => {
  const act = vi.fn();
  const doc = { ...base, noun: 'noun/1', name: 'Funded', sides: ['noun/1', 'noun/2'], kind: 'goal',
    statement: [{ id: 'statement/5', statement: 'statement/5', op: 'state', part: 'why', actor: 'witness:a', recorded: '2026-12-01', text: 'So it stands' }],
    placements: [{ id: 'propose_side/1', op: 'propose_side', actor: 'resident:r', recorded: '2026-12-02', statement: 'statement/5', side: 'noun/1', state: 'open' }] };
  render(<NounPage doc={doc} docs={[doc]} open={vi.fn()} act={act} />);
  fireEvent.click(screen.getByText('Sign off: noun/2'));
  expect(act).toHaveBeenCalledWith({ op: 'sign_side', noun: 'noun/1', part: 'statement/5', side: 'noun/2' });
});

it('offers only the picker on a status part, naming what replaces it', () => {
  const act = vi.fn();
  const other = { ...base, noun: 'noun/3', name: 'Lantern two', sides: ['noun/3'], kind: 'project',
    statement: [{ id: 'statement/9', statement: 'statement/9', op: 'state', part: 'what', actor: 'witness:a', recorded: '2026-12-01', text: 'Brighter.' }] };
  const doc = { ...base, noun: 'noun/1', name: 'Lantern', sides: ['noun/1'], kind: 'project',
    statement: [{ id: 'statement/7', statement: 'statement/2', op: 'state', part: 'status', status: 'met', actor: 'witness:a', recorded: '2026-12-01', text: 'Status: met' }] };
  render(<NounPage doc={doc} docs={[doc, other]} open={vi.fn()} act={act} />);
  expect(screen.queryByText('Change')).toBeNull();
  fireEvent.change(screen.getByLabelText('Part'), { target: { value: 'status' } });
  fireEvent.change(screen.getByLabelText('Status'), { target: { value: 'replaced' } });
  expect((screen.getByText('Set status') as HTMLButtonElement).disabled).toBe(true);
  fireEvent.change(screen.getByLabelText('Replaced by'), { target: { value: 'noun/3' } });
  fireEvent.click(screen.getByText('Set status'));
  expect(act).toHaveBeenCalledWith({ op: 'state', noun: 'noun/1', part: 'status', status: 'replaced', replaced_by: 'noun/3', revises: 'statement/2' });
});

const framingPart = (id: string, state: string, text: string, offer = false) => ({ id, statement: id, op: 'framing', actor: 'platform', recorded: '2026-12-01', text, state, offer });

it('lists every line of hers on offer together, framing and goal alike', () => {
  const act = vi.fn();
  const lantern = { ...base, noun: 'noun/1', name: 'Lantern', sides: ['noun/1'], kind: 'project', statement: [],
    offers: [{ id: 'observation/4', op: 'observe', actor: 'resident:migrated', recorded: '2026-12-01', text: 'Ask the guild.', state: 'offered' },
      { id: 'observation/5', op: 'observe', actor: 'resident:migrated', recorded: '2026-12-01', text: 'Already adopted.', state: 'adopted' }] };
  const goals = { cut_over: true, migrated: null, list: [{ framing: 'framing/1' }, { noun: 'noun/1' }, { framing: 'framing/2' }],
    framing: [framingPart('framing/1', 'current', 'Sam keeps these.'), framingPart('framing/2', 'offered', 'Added by her.', true), framingPart('framing/3', 'current', 'Adopted line.', true)] };
  render(<GoalsList goals={goals} docs={[lantern]} act={act} busy={false} />);
  expect(screen.getByText('Lines she wrote, offered to you')).toBeTruthy();
  expect(screen.getByText('Added by her.')).toBeTruthy();
  expect(screen.getByText('Ask the guild.')).toBeTruthy();
  expect(screen.queryByText('Already adopted.')).toBeNull();
  expect(screen.queryByText('Adopted line.')).toBeNull();
  fireEvent.click(screen.getAllByText('Adopt as yours')[1]);
  expect(act).toHaveBeenCalledWith({ op: 'adopt', noun: 'noun/1', part: 'observation/4' });
  fireEvent.click(screen.getAllByText('Adopt as yours')[0]);
  expect(act).toHaveBeenCalledWith({ op: 'adopt', noun: undefined, part: 'framing/2' });
});

it('sends his whole list back on a move, and writes, changes, withdraws and sets the domain of his framing', async () => {
  const act = vi.fn();
  const list = [{ framing: 'framing/1' }, { framing: 'framing/0' }, { noun: 'noun/1', heading: '## Lantern\n\n', name: 'Lantern', tail: '' }];
  const goals = { cut_over: true, migrated: null, list,
    framing: [{ ...framingPart('framing/1', 'current', 'Sam keeps these.'), id: 'framing/1b', statement: 'framing/1' }, framingPart('framing/0', 'past', 'Withdrawn line.')] };
  render(<GoalsList goals={goals} docs={[]} act={act} busy={false} />);
  expect(screen.queryByText('Withdrawn line.')).toBeNull();
  fireEvent.click(screen.getAllByText('Down')[0]);
  expect(act).toHaveBeenCalledWith({ op: 'list', entries: [list[1], list[0], list[2]] });
  fireEvent.click(screen.getByText('Withdraw'));
  expect(act).toHaveBeenCalledWith({ op: 'withdraw', part: 'framing/1b' });
  fireEvent.click(screen.getByText('Change'));
  fireEvent.change(screen.getByLabelText('Change'), { target: { value: 'Sam keeps these, mostly.' } });
  fireEvent.click(screen.getByText('Save'));
  expect(act).toHaveBeenCalledWith({ op: 'framing', text: 'Sam keeps these, mostly.', revises: 'framing/1' });
  // The box closes once the act succeeds.
  await waitFor(() => expect(screen.queryByText('Save')).toBeNull());
  fireEvent.click(screen.getByText('Set its domain'));
  fireEvent.change(screen.getByLabelText('Set its domain'), { target: { value: ' recovery ' } });
  fireEvent.click(screen.getByText('Save'));
  expect(act).toHaveBeenCalledWith({ op: 'domain', part: 'framing/1b', domain: 'recovery' });
  await waitFor(() => expect(screen.queryByText('Save')).toBeNull());
  fireEvent.click(screen.getByText('Write framing'));
  fireEvent.change(screen.getByLabelText('Write framing'), { target: { value: 'Evenings are for sailing.' } });
  fireEvent.click(screen.getByText('Save'));
  expect(act).toHaveBeenCalledWith({ op: 'framing', text: 'Evenings are for sailing.' });
});

it('starts a goal or project of his with a name, a kind and a first part', () => {
  const act = vi.fn();
  render(<GoalsList goals={{ cut_over: true, migrated: null, list: [], framing: [] }} docs={[]} act={act} busy={false} />);
  fireEvent.click(screen.getByText('Start a goal or project'));
  fireEvent.change(screen.getByLabelText('Name'), { target: { value: ' Learn to sail ' } });
  fireEvent.change(screen.getByLabelText('Kind'), { target: { value: 'project' } });
  fireEvent.change(screen.getByLabelText('First part'), { target: { value: 'why' } });
  fireEvent.change(screen.getByLabelText('Its words'), { target: { value: 'Out by June.' } });
  fireEvent.click(screen.getByText('Start'));
  expect(act).toHaveBeenCalledWith({ op: 'create', name: 'Learn to sail', kind: 'project', part: 'why', text: 'Out by June.', domain: 'common_room' });
});
