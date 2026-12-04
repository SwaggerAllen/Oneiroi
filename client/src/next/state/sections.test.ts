import { describe, expect, it } from 'vitest';
import { chatPath, chatView, monthPath, operatorPath, operatorSection, regressionPath, regressionPlace, timeMonth, timePath, timeView } from './sections';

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

  it('Time: this month at the root, another at month/YYYY-MM (client#32)', () => {
    const now = { year: 2026, month: 12 };
    expect(timeMonth('')).toBeNull();
    expect(timeMonth('month/2026-11')).toEqual({ year: 2026, month: 11 });
    expect(timeMonth('month/2026-13')).toBeNull();
    expect(timeMonth('day/2026-11-04')).toBeNull();
    expect(timeView('month/2026-11')).toBe('calendar');
    expect(monthPath({ year: 2026, month: 12 }, now)).toBe('');
    expect(monthPath({ year: 2026, month: 3 }, now)).toBe('month/2026-03');
    expect(monthPath({ year: 2027, month: 1 }, now)).toBe('month/2027-01');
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
