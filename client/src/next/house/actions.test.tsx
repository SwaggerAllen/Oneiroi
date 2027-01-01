import { cleanup, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it } from 'vitest';
import type { QueueAction } from '../../api/types';
import * as css from '../settings/settings.css';
import { ActionButton, ConfirmButton } from './actions';

afterEach(cleanup);

const take = (enabled: boolean): QueueAction => ({ action: 'take', enabled, on: null, returns: [], reasons: [], needs: [], ends_listen: false }) as QueueAction;

describe('a held action reads disabled, never as the primary', () => {
  it('a primary ActionButton the list holds wears the secondary style; enabled, the primary', () => {
    render(<ActionButton a={take(false)} label="Take" primary onPress={() => {}} />);
    const held = screen.getByRole('button', { name: 'Take' });
    expect(held.getAttribute('aria-disabled')).toBe('true');
    expect(held.className).not.toContain(css.primary);
    expect(held.className).toContain(css.secondary);
    cleanup();
    render(<ActionButton a={take(true)} label="Take" primary onPress={() => {}} />);
    expect(screen.getByRole('button', { name: 'Take' }).className).toContain(css.primary);
  });

  it('a confirm waiting on a missing input wears the secondary style; given it, the primary', () => {
    render(<ConfirmButton label="Ask for changes" missing="note" saving={false} onPress={() => {}} />);
    const held = screen.getAllByRole('button')[0];
    expect(held.getAttribute('aria-disabled')).toBe('true');
    expect(held.className).not.toContain(css.primary);
    cleanup();
    render(<ConfirmButton label="Ask for changes" missing={null} saving={false} onPress={() => {}} />);
    expect(screen.getByRole('button', { name: 'Ask for changes' }).className).toContain(css.primary);
  });
});
