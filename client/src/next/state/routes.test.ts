import { beforeEach, describe, expect, it } from 'vitest';
import { parseWorkPath, workPath, workPageName, workTabOf } from '../house/workRoutes';
import { barTarget, stackOf, useNavMemory } from './nav';
import { homePath, legacyPath, parsePlace, placeHref, placePath, rootOf, tabHref, tabPath } from './routes';

// The address is where you are (client#30).

describe('places', () => {
  it('parses and formats a resident’s tab with a path', () => {
    const place = parsePlace('/r/lily/records/doc/etymologies/oneiric.md');
    expect(place).toEqual({ at: 'resident', slug: 'lily', tab: 'records', path: 'doc/etymologies/oneiric.md' });
    expect(placePath(place!)).toBe('/r/lily/records/doc/etymologies/oneiric.md');
    expect(placeHref({ at: 'resident', slug: 'lily', tab: 'chat', path: '' })).toBe('#/r/lily/chat');
  });

  it('encodes each segment, and reads it back', () => {
    const path = tabPath({ kind: 'resident', slug: 'lily' }, 'records', 'doc/notes/a lake.md');
    expect(path).toBe('/r/lily/records/doc/notes/a%20lake.md');
    expect(parsePlace(path)).toEqual({ at: 'resident', slug: 'lily', tab: 'records', path: 'doc/notes/a lake.md' });
  });

  it('names the house’s tabs its own way, the soul tab its charter', () => {
    expect(parsePlace('/house/charter')).toEqual({ at: 'house', tab: 'soul', path: '' });
    expect(tabPath({ kind: 'house' }, 'soul')).toBe('/house/charter');
    expect(parsePlace('/house/records/doc/threads/x.md')).toEqual({ at: 'house', tab: 'records', path: 'doc/threads/x.md' });
    expect(parsePlace('/house/soul')).toBeNull();
  });

  it('reads her succession, Work, a settings page and the operator', () => {
    expect(parsePlace('/r/lily/succession/judge/12')).toEqual({ at: 'succession', slug: 'lily', path: 'judge/12' });
    expect(parsePlace('/r/lily/succession')).toEqual({ at: 'succession', slug: 'lily', path: '' });
    expect(parsePlace('/work/doc/lily:design/x.md@4e1c9a2')).toEqual({ at: 'work', path: 'doc/lily:design/x.md@4e1c9a2' });
    expect(parsePlace('/work')).toEqual({ at: 'work', path: '' });
    expect(parsePlace('/settings/regression/catalog')).toEqual({ at: 'settings', section: 'regression', path: 'catalog' });
    expect(parsePlace('/operator')).toEqual({ at: 'operator', path: '' });
    expect(parsePlace('/operator/triage')).toEqual({ at: 'operator', path: 'triage' });
    expect(placePath({ at: 'operator', path: 'spans' })).toBe('/operator/spans');
  });

  it('reads nothing it does not know as a place', () => {
    for (const old of ['', '/', '/chat', '/records/doc/x', '/settings/queue/task/9', '/settings/succession', '/settings/nowhere', '/r/lily', '/r/lily/nowhere', '/welcome']) {
      expect(parsePlace(old)).toBeNull();
    }
  });

  it('keeps the place inside Work: the house queue’s task, activity and document', () => {
    const place = parsePlace(placePath({ at: 'work', path: 'doc/lily:design/x.md@4e1c9a2' }));
    expect(place).toEqual({ at: 'work', path: 'doc/lily:design/x.md@4e1c9a2' });
    expect(parseWorkPath('doc/lily:design/x.md@4e1c9a2')).toEqual({ page: 'doc', citation: 'lily:design/x.md@4e1c9a2' });
    // Opened for one review activity (client#41): the query names it.
    expect(parseWorkPath('doc/lily:design/x.md@4e1c9a2?review=9.2')).toEqual({ page: 'doc', citation: 'lily:design/x.md@4e1c9a2', review: '9.2' });
    expect(parseWorkPath('task/9')).toEqual({ page: 'task', number: 9 });
    expect(parseWorkPath('task/9/act/9.2')).toEqual({ page: 'activity', number: 9, act: '9.2' });
    expect(parseWorkPath('task/9/new')).toEqual({ page: 'new-activity', number: 9 });
    expect(parseWorkPath('new/house/strut:doc/a.md')).toEqual({ page: 'new-task', citation: 'house/strut:doc/a.md' });
    expect(parseWorkPath('template/doc-to-pr/act/2.1')).toEqual({ page: 'template-activity', name: 'doc-to-pr', at: '2.1' });
    expect(parseWorkPath('task/zero')).toEqual({ page: 'list' });
  });

  it('links a tab in a workspace, and in the old shape from Work', () => {
    expect(tabHref({ kind: 'resident', slug: 'lily' }, { tab: 'chat', path: 'turn/s1/t2' })).toBe('#/r/lily/chat/turn/s1/t2');
    expect(tabHref({ kind: 'house' }, { tab: 'records', path: 'doc/x.md' })).toBe('#/house/records/doc/x.md');
    expect(tabHref(null, { tab: 'records', path: 'doc/x.md' })).toBe('#/records/doc/x.md');
  });
});

describe('roots', () => {
  const residents = [
    { id: 'r1', slug: 'lily' },
    { id: 'r2', slug: 'ada' },
  ];

  it('a subject’s root is her chat, the house’s chat, or Work', () => {
    expect(rootOf({ kind: 'resident', slug: 'ada' })).toBe('/r/ada/chat');
    expect(rootOf({ kind: 'house' })).toBe('/house/chat');
    expect(rootOf({ kind: 'work' })).toBe('/work');
  });

  it('an empty address goes to the last subject’s root, else the first resident’s', () => {
    expect(homePath('r2', residents)).toBe('/r/ada/chat');
    expect(homePath('house', residents)).toBe('/house/chat');
    expect(homePath('work', residents)).toBe('/work');
    expect(homePath(null, residents)).toBe('/r/lily/chat');
    expect(homePath('gone', residents)).toBe('/r/lily/chat');
  });
});

describe('old addresses (client#30)', () => {
  const ctx = { resident: 'lily', home: '/house/chat' };

  it('a tab’s old address opens that tab of the last resident, at the same place', () => {
    expect(legacyPath('/chat', ctx)).toBe('/r/lily/chat');
    expect(legacyPath('/chat/turn/s1/t2', ctx)).toBe('/r/lily/chat/turn/s1/t2');
    expect(legacyPath('/time/day/2026-11-09', ctx)).toBe('/r/lily/time/day/2026-11-09');
    expect(legacyPath('/records/doc/notes/a%20lake.md', ctx)).toBe('/r/lily/records/doc/notes/a%20lake.md');
    expect(legacyPath('/soul/agreement', ctx)).toBe('/r/lily/soul/agreement');
    expect(legacyPath('/records', { resident: null, home: '/house/chat' })).toBe('/house/chat');
  });

  it('the house queue’s old addresses open Work, at the same place', () => {
    expect(legacyPath('/settings/queue', ctx)).toBe('/work');
    expect(legacyPath('/settings/queue/task/12/act/12.1', ctx)).toBe('/work/task/12/act/12.1');
    // The retired Work queue page opens the house queue (sunna#106).
    expect(legacyPath('/settings/work', ctx)).toBe('/work');
  });

  it('her succession’s old address opens it under her', () => {
    expect(legacyPath('/settings/succession', ctx)).toBe('/r/lily/succession');
    expect(legacyPath('/settings/succession/judge/3', ctx)).toBe('/r/lily/succession/judge/3');
  });

  it('a bare workspace opens its chat; empty, welcome and unknown go to the last subject’s root', () => {
    expect(legacyPath('/r/ada', ctx)).toBe('/r/ada/chat');
    expect(legacyPath('/r/ada/nowhere', ctx)).toBe('/r/ada/chat');
    expect(legacyPath('/house', ctx)).toBe('/house/chat');
    expect(legacyPath('/house/soul', ctx)).toBe('/house/chat');
    expect(legacyPath('', ctx)).toBe('/house/chat');
    expect(legacyPath('/', ctx)).toBe('/house/chat');
    expect(legacyPath('/welcome', ctx)).toBe('/house/chat');
    expect(legacyPath('/settings/nowhere', ctx)).toBe('/house/chat');
  });

  it('every redirect lands on a place', () => {
    for (const old of ['/chat/mail', '/settings/queue/task/9', '/settings/work', '/settings/succession/pool', '/r/ada', '/house']) {
      expect(parsePlace(legacyPath(old, ctx))).not.toBeNull();
    }
  });
});

describe('the tabs’ memory', () => {
  beforeEach(() => useNavMemory.setState(useNavMemory.getInitialState(), true));
  const lily = { kind: 'resident' as const, slug: 'lily' };

  it('pushes a new place on the tab’s stack, and cuts back to one already on it', () => {
    const m = useNavMemory.getState();
    m.visit('/r/lily', 'records', 'doc/a');
    m.visit('/r/lily', 'records', 'doc/b');
    expect(stackOf(useNavMemory.getState(), lily, 'records')).toEqual(['', 'doc/a', 'doc/b']);
    m.visit('/r/lily', 'records', 'doc/a');
    expect(stackOf(useNavMemory.getState(), lily, 'records')).toEqual(['', 'doc/a']);
    m.visit('/r/lily', 'records', '');
    expect(stackOf(useNavMemory.getState(), lily, 'records')).toEqual(['']);
  });

  it('keeps each workspace’s tabs apart, and the tab each was last on', () => {
    const m = useNavMemory.getState();
    m.visit('/r/lily', 'records', 'doc/a');
    m.visit('/r/ada', 'time', 'day/2026-11-09');
    expect(stackOf(useNavMemory.getState(), { kind: 'resident', slug: 'ada' }, 'records')).toEqual(['']);
    expect(useNavMemory.getState().lastTab).toEqual({ '/r/lily': 'records', '/r/ada': 'time' });
  });

  it('opens every bar’s tab by one rule: where it was left, its root never visited, and the tab you are on its root', () => {
    const m = useNavMemory.getState();
    // Work's bar: its paths are its whole Work paths, each tab's root its own.
    m.visit('/work', 'backlog', 'task/3', '');
    m.visit('/work', 'backlog', 'task/3/act/3.2', '');
    m.visit('/work', 'questions', 'questions?task=3', 'questions');
    const s = useNavMemory.getState();
    expect(barTarget(s, '/work', 'backlog', 'questions', '')).toBe('task/3/act/3.2');
    expect(barTarget(s, '/work', 'questions', 'backlog', 'questions')).toBe('questions?task=3');
    expect(barTarget(s, '/work', 'chat', 'backlog', 'chat')).toBe('chat');
    expect(barTarget(s, '/work', 'backlog', 'backlog', '')).toBe('');
    // Scopes are apart: a workspace's records tab knows nothing of Work's.
    expect(barTarget(s, '/r/lily', 'records', 'chat', '')).toBe('');
    expect(useNavMemory.getState().lastTab['/work']).toBe('questions');
  });
});

describe('Backlog routes (client#145)', () => {
  it('21, 22, 25–29 validates only the first from and preserves its query', () => {
    for (const from of ['?label=bug&label=ops', 'history?project=ui', 'triage?all=true', 'templates']) {
      expect(parseWorkPath(workPath.newTask(undefined, from) + '&from=templates')).toEqual({ page: 'new-task', citation: null, from });
    }
    for (const from of ['', 'task/9', 'https://example.com', 'history/more', '/triage']) {
      expect(parseWorkPath('new?from=' + encodeURIComponent(from) + '&from=templates')).toEqual({ page: 'new-task', citation: null });
    }
    expect(parseWorkPath('spin-offs')).toEqual({ page: 'list' });
  });

  it('30 ignores from on citations', () => {
    expect(parseWorkPath('new/lily:design/x.md?from=history')).toEqual({ page: 'new-task', citation: 'lily:design/x.md' });
  });

  it('34 names pages under Backlog', () => {
    for (const path of ['history', 'templates', 'triage']) {
      expect(workTabOf(path)).toBe('backlog');
      expect(workPageName(parseWorkPath(path))).toBe(path[0].toUpperCase() + path.slice(1));
    }
  });
});
