import { describe, expect, it } from 'vitest';
import { chatPath, chatView, operatorPath, operatorSection, regressionPath, regressionPlace, timePath, timeView } from './sections';

// The sections a tab or page keeps in its address (client#31): each read
// back from the path it writes, its default the root.

describe('sections in the address', () => {
  it('Chat: the conversation at the root and at a turn, Sessions and Mail by name', () => {
    expect(chatView('')).toBe('conversation');
    expect(chatView('turn/s1/t2')).toBe('conversation');
    expect(chatView('sessions')).toBe('sessions');
    expect(chatView('mail')).toBe('mail');
    for (const v of ['conversation', 'sessions', 'mail'] as const) expect(chatView(chatPath(v))).toBe(v);
  });

  it('Time: the calendar at the root and on a day, Rhythm by name', () => {
    expect(timeView('')).toBe('calendar');
    expect(timeView('day/2026-12-04')).toBe('calendar');
    expect(timeView('rhythm')).toBe('rhythm');
    expect(timePath('calendar')).toBe('');
  });

  it('Regression: trials at the root, the runs, one run, the catalog', () => {
    expect(regressionPlace('')).toEqual({ view: 'trials', run: null });
    expect(regressionPlace('runs')).toEqual({ view: 'runs', run: null });
    expect(regressionPlace('runs/run-1')).toEqual({ view: 'runs', run: 'run-1' });
    expect(regressionPlace('catalog')).toEqual({ view: 'catalog', run: null });
    expect(regressionPath('runs', 'run-1')).toBe('runs/run-1');
    expect(regressionPath('trials')).toBe('');
  });

  it('the operator: the queue at the root, an unknown section the queue', () => {
    expect(operatorSection('')).toBe('queue');
    expect(operatorSection('triage')).toBe('triage');
    expect(operatorSection('nowhere')).toBe('queue');
    expect(operatorPath('queue')).toBe('');
  });
});
