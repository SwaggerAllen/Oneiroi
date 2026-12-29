import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { OwnLayerMove, ReopenFinished } from './OwnLayer';
import { movedPast, ownLayerVerdict, returnedAfter } from './queueText';

// Task #22 (the witness, 2026-12-01): the promote skipped beside its
// draft, the reviews after it, one blocked out of runs.
const a = (act_id: string, status: string) => ({ act_id, status });
const task22 = [
  [a('22.1', 'done'), a('22.2', 'skipped')],
  [a('22.3', 'blocked'), a('22.4', 'pending')],
];

afterEach(cleanup);

describe('own layer (sunna#131)', () => {
  it('is allowed past later work blocked or ready, and says it returns to waiting', () => {
    const onMove = vi.fn();
    render(<OwnLayerMove layers={task22} actId="22.2" taskOpen note="after the draft" busy={false} onMove={onMove} />);
    fireEvent.click(screen.getByRole('button', { name: 'Move to its own layer' }));
    const confirm = screen.getByRole('button', { name: /Later work returns to waiting: 22\.3\./ });
    fireEvent.click(confirm);
    expect(onMove).toHaveBeenCalledTimes(1);
  });

  it('is disabled with the check that refuses it', () => {
    render(<OwnLayerMove layers={task22} actId="22.1" taskOpen note="again" busy={false} onMove={() => {}} />);
    expect((screen.getByRole('button', { name: 'Move to its own layer' }) as HTMLButtonElement).disabled).toBe(true);
    expect(screen.getByText(/22\.1 is done; running finished work again is a reopen first/)).toBeTruthy();
  });

  it('waits for a note', () => {
    render(<OwnLayerMove layers={task22} actId="22.2" taskOpen note="" busy={false} onMove={() => {}} />);
    expect((screen.getByRole('button', { name: 'Move to its own layer' }) as HTMLButtonElement).disabled).toBe(true);
  });

  it('names each refusal as the server does', () => {
    expect(ownLayerVerdict([[a('1.1', 'pending')]], '1.1', true)).toEqual({ ok: false, why: '1.1 is alone in its layer already' });
    expect(ownLayerVerdict(task22, '22.2', false)).toEqual({ ok: false, why: 'the task is not open' });
    const past = [[a('1.1', 'done'), a('1.2', 'skipped')], [a('1.3', 'done')]];
    expect(ownLayerVerdict(past, '1.2', true)).toEqual({ ok: false, why: '1.3 after 1.2 has finished or been decided' });
    expect(movedPast([[a('1.1', 'done')], [{ act_id: '1.2', status: 'active', awaiting_merge: true }]], '1.1')).toEqual(['1.2']);
    expect(returnedAfter(task22, '22.2')).toEqual(['22.3']);
  });
});

describe('reopen a skipped step (sunna#132)', () => {
  it('is disabled with the server\'s words when its plugin refuses a reopen, or it was skipped with nothing to do (sunna/queue#33)', () => {
    const once = [[{ act_id: '1.1', status: 'done', reopen_refused: 'its work cannot be done twice' }], [a('1.2', 'pending')]];
    render(<ReopenFinished layers={once} actId="1.1" note="again" busy={false} onReopen={() => {}} />);
    expect((screen.getByRole('button', { name: 'Reopen' }) as HTMLButtonElement).disabled).toBe(true);
    expect(screen.getByText(/1\.1 cannot be reopened: its work cannot be done twice/)).toBeTruthy();
  });

  it('reopens past later work blocked, saying it returns to waiting', () => {
    const onReopen = vi.fn();
    render(<ReopenFinished layers={task22} actId="22.2" note="share it properly" busy={false} onReopen={onReopen} />);
    fireEvent.click(screen.getByRole('button', { name: 'Reopen' }));
    fireEvent.click(screen.getByRole('button', { name: /Reopen it\? Later work returns to waiting/ }));
    expect(onReopen).toHaveBeenCalledTimes(1);
  });

  it('is disabled once later work has finished', () => {
    const past = [[a('1.1', 'skipped')], [a('1.2', 'done')]];
    render(<ReopenFinished layers={past} actId="1.1" note="late" busy={false} onReopen={() => {}} />);
    expect((screen.getByRole('button', { name: 'Reopen' }) as HTMLButtonElement).disabled).toBe(true);
    expect(screen.getByText(/1\.2 after 1\.1 has finished or been decided/)).toBeTruthy();
  });
});
