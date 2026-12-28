import { render, screen } from '@testing-library/react';
import { expect, it, vi } from 'vitest';
import { NounPage } from './Nouns';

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
