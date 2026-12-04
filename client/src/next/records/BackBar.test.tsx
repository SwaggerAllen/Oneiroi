import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { useNavMemory } from '../state/nav';
import { SubjectContext } from '../state/resident';
import { here, startAt } from '../state/testing';
import { BackBar, placeName } from './BackBar';

const LILY = { id: 'r1', slug: 'lily', name: 'Lily' };

describe('back in Records (2026-11-17)', () => {
  afterEach(() => {
    cleanup();
    useNavMemory.setState(useNavMemory.getInitialState(), true);
  });

  it('names a place as the reader would', () => {
    expect(placeName('')).toBe('Records');
    expect(placeName('doc/writing/the-bake-off.md')).toBe('the bake off');
    expect(placeName('dir/writing')).toBe('writing');
    expect(placeName('history/writing/the-bake-off.md')).toBe('History of the bake off');
  });

  it('steps back to the record it came from, or straight to Records', () => {
    startAt('#/r/lily/records/doc/scenes/2026-11-01.md');
    useNavMemory.setState({ stacks: { '/r/lily|records': ['', 'doc/writing/weir.md', 'doc/scenes/2026-11-01.md'] } });
    const back = vi.fn();
    render(
      <SubjectContext.Provider value={LILY}>
        <BackBar onBack={back} />
      </SubjectContext.Provider>,
    );
    fireEvent.click(screen.getByRole('button', { name: '‹ weir' }));
    expect(back).toHaveBeenCalled();
    fireEvent.click(screen.getByRole('button', { name: 'Records' }));
    expect(here()).toEqual({ at: 'resident', slug: 'lily', tab: 'records', path: '' });
  });

  it('one step from the root is only the one button', () => {
    startAt('#/r/lily/records/doc/writing/weir.md');
    render(
      <SubjectContext.Provider value={LILY}>
        <BackBar onBack={() => undefined} />
      </SubjectContext.Provider>,
    );
    expect(screen.getByRole('button', { name: '‹ Records' })).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Records' })).toBeNull();
  });
});
