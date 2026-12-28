import { fireEvent, render, screen } from '@testing-library/react';
import { expect, it, vi } from 'vitest';
import { EventSection, NounPage } from './Nouns';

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
