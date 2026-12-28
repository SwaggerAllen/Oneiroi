import { fireEvent, render, screen } from '@testing-library/react';
import { expect, it, vi } from 'vitest';
import { NounPage } from './Nouns';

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
