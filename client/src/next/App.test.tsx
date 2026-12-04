import { act, cleanup, screen, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { installApi } from '../stories/mockApi';
import { App } from './App';
import { queries } from './state/queries';
import { useSubjectChoice } from './state/subject';
import { startAt } from './state/testing';

// The app's own router over the window's hash (client#30): old addresses
// and bookmarks are sent where they mean now, and the layouts resolve
// the subject the address names. The app brings its own router, so this
// renders without the one the test setup gives every other screen.
const { render } = await vi.importActual<typeof import('@testing-library/react')>('@testing-library/react');

window.matchMedia ??= (query: string) =>
  ({ matches: false, media: query, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList;
Element.prototype.animate ??= () => ({ finished: Promise.resolve(), cancel: () => undefined, onfinish: null }) as unknown as Animation;

const residents = [
  { id: 'r1', slug: 'lily', name: 'Lily', state: 'awake' },
  { id: 'r2', slug: 'ada', name: 'Ada', state: 'awake' },
];

beforeEach(() => {
  queries.clear();
  installApi({ me: { account_id: 'a1', email: 'w@example.com', residents: ['r1', 'r2'], roles: [] } as never, residents: residents as never, unread: { residents: [], house: null } });
  useSubjectChoice.setState({ id: null, resident: null, waking: false });
});
afterEach(cleanup);

async function arrive(from: string) {
  startAt(from);
  await act(async () => {
    render(<App />);
  });
}

describe('old addresses (client#30)', () => {
  it.each([
    ['#/chat/mail', '#/r/lily/chat/mail'],
    ['#/records/doc/notes/a%20lake.md', '#/r/lily/records/doc/notes/a%20lake.md'],
    ['#/time', '#/r/lily/time'],
    ['#/soul/agreement', '#/r/lily/soul/agreement'],
    ['#/settings/queue/task/12/act/12.1', '#/work/task/12/act/12.1'],
    ['#/settings/work', '#/work'],
    ['#/settings/succession/judge', '#/r/lily/succession/judge'],
    ['#/r/ada', '#/r/ada/chat'],
    ['#/house', '#/house/chat'],
    ['#/welcome', '#/r/lily/chat'],
    ['', '#/r/lily/chat'],
    ['#/nowhere/at/all', '#/r/lily/chat'],
  ])('%s opens %s', async (from, to) => {
    await arrive(from);
    await waitFor(() => expect(window.location.hash).toBe(to));
  });

  it('a tab’s old address opens the last resident’s, and an empty one the last subject’s root', async () => {
    useSubjectChoice.setState({ id: 'house', resident: 'r2' });
    await arrive('#/records/doc/x.md');
    await waitFor(() => expect(window.location.hash).toBe('#/r/ada/records/doc/x.md'));
    cleanup();
    useSubjectChoice.setState({ id: 'house', resident: 'r2' });
    await arrive('#/');
    await waitFor(() => expect(window.location.hash).toBe('#/house/chat'));
  });

  it('a settings page opens over the last resident', async () => {
    useSubjectChoice.setState({ id: 'r2', resident: 'r2' });
    await arrive('#/settings/ledger');
    expect(await screen.findByRole('button', { name: 'Ada, choose a subject' })).toBeTruthy();
    expect(window.location.hash).toBe('#/settings/ledger');
  });
});

describe('the address names the subject (client#30)', () => {
  it('her layout is hers, and remembered as the last subject', async () => {
    await arrive('#/r/ada/records');
    expect(await screen.findByRole('button', { name: 'Ada, choose a subject' })).toBeTruthy();
    expect(useSubjectChoice.getState()).toMatchObject({ id: 'r2', resident: 'r2' });
  });

  it('an unknown resident goes to the last subject’s root', async () => {
    await arrive('#/r/nobody/chat');
    await waitFor(() => expect(window.location.hash).toBe('#/r/lily/chat'));
  });

  it('Work is its own subject, with its own header', async () => {
    await arrive('#/work');
    expect(await screen.findByRole('button', { name: 'Work, choose a subject' })).toBeTruthy();
    expect(useSubjectChoice.getState().id).toBe('work');
  });
});
