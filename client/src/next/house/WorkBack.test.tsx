import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { useNavMemory } from '../state/nav';
import { here, startAt } from '../state/testing';
import { WorkBack } from './WorkBack';
import { workPageName, parseWorkPath } from './workRoutes';

describe('back in Work (the witness, 2026-12-08)', () => {
  afterEach(() => {
    cleanup();
    useNavMemory.setState(useNavMemory.getInitialState(), true);
  });

  it('names a queue page as a back link says it', () => {
    expect(workPageName(parseWorkPath(''))).toBe('Work');
    expect(workPageName(parseWorkPath('task/12'))).toBe('Task #12');
    expect(workPageName(parseWorkPath('task/12/act/12.7'))).toBe('12.7');
    expect(workPageName(parseWorkPath('doc/house/rook:doc/plans/week.md'))).toBe('The document');
  });

  it('with no queue page before it, goes to its parent, and to Work beside it', () => {
    startAt('#/work/task/12/act/12.7');
    render(<WorkBack parent="task/12" labels={{ 'task/12': 'db-access consent build' }} />);
    fireEvent.click(screen.getByRole('button', { name: 'Work' }));
    expect(here()).toEqual({ at: 'work', path: '' });
  });

  it("names its parent by the label given, and a page whose parent is Work has Work alone", () => {
    startAt('#/work/task/12/act/12.7');
    render(<WorkBack parent="task/12" labels={{ 'task/12': 'db-access consent build' }} />);
    fireEvent.click(screen.getByRole('button', { name: '‹ db-access consent build' }));
    expect(here()).toEqual({ at: 'work', path: 'task/12' });
    cleanup();

    startAt('#/work/task/12');
    render(<WorkBack parent="" />);
    expect(screen.getByRole('button', { name: '‹ Work' })).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Work' })).toBeNull();
  });

  it('names the queue page it came from, not its parent, when that is the page before it', () => {
    window.history.replaceState({ idx: 1 }, '', '#/work/task/12/act/12.7');
    useNavMemory.setState({ entries: { 0: '/work/doc/house/rook:doc/plans/week.md', 1: '/work/task/12/act/12.7' } });
    render(<WorkBack parent="task/12" labels={{ 'task/12': 'db-access consent build' }} />);
    expect(screen.getByRole('button', { name: '‹ The document' })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Work' })).toBeTruthy();
  });

  it('reached from outside Work, steps back the way it came, with Work beside it', () => {
    startAt('#/work/doc/house/rook:doc/plans/week.md');
    const back = vi.fn();
    render(<WorkBack parent="" onPrevious={back} />);
    fireEvent.click(screen.getByRole('button', { name: '‹ Back' }));
    expect(back).toHaveBeenCalled();
    expect(screen.getByRole('button', { name: 'Work' })).toBeTruthy();
  });
});
