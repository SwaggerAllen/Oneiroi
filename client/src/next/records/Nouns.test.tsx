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
