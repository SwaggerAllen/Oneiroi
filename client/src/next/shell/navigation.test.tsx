import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { useState, type ReactNode } from 'react';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { installApi } from '../../stories/mockApi';
import { WorkHome } from '../App';
import { HouseHome } from '../house/HouseHome';
import { draftKey, useDraft } from '../state/drafts';
import { useNav, useNavMemory } from '../state/nav';
import { timeView } from '../state/sections';
import { SubjectContext, type Subject } from '../state/resident';
import type { Tab } from '../state/routes';
import { useShell } from '../state/store';
import { useSubjectChoice } from '../state/subject';
import { here, startAt } from '../state/testing';
import { DEFAULT_SEEDS } from '../theme/derive';
import { useResidentTheme } from '../theme/useResidentTheme';
import { SubjectSheet } from './Overlays';
import { Shell } from './Shell';

// Andrew's three bugs (2026-12-04), each fixed by the address being the
// one source of truth (client#30).

const MIRA: Subject = { id: 'r1', slug: 'mira', name: 'Mira' };
const HERS = { ground: '#10140c', resident: '#f5c27e', witness: '#9ee7a5' };

// jsdom has no matchMedia (useWide, the motion) nor Element.animate (the tab dissolve).
window.matchMedia ??= (query: string) =>
  ({ matches: false, media: query, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList;
Element.prototype.animate ??= () => ({ finished: Promise.resolve(), cancel: () => undefined, onfinish: null }) as unknown as Animation;

function frame(subject: Subject, children: ReactNode) {
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return (
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={subject}>{children}</SubjectContext.Provider>
    </QueryClientProvider>
  );
}

beforeEach(() => {
  installApi({ residents: [{ id: 'r1', name: 'Mira', slug: 'mira', state: 'awake' }] as never, me: { account_id: 'a1', email: 'w@example.com', residents: ['r1'] } as never, unread: { residents: [], house: null } });
  useShell.setState(useShell.getInitialState(), true);
  useNavMemory.setState(useNavMemory.getInitialState(), true);
  useSubjectChoice.setState(useSubjectChoice.getInitialState(), true);
});
afterEach(cleanup);

describe('bug 1: choosing the subject already shown', () => {
  it('goes to her chat from her Records', async () => {
    startAt('#/r/mira/records/doc/notes/the-lake.md');
    useShell.setState({ overlay: 'subject' });
    render(frame(MIRA, <SubjectSheet />));
    fireEvent.click(await screen.findByRole('button', { name: /^Mira/ }));
    expect(here()).toEqual({ at: 'resident', slug: 'mira', tab: 'chat', path: '' });
    expect(useShell.getState().overlay).toBeNull();
  });

  it('goes to her chat from her succession, and the house and Work to theirs', async () => {
    startAt('#/r/mira/succession/pool');
    render(frame(MIRA, <SubjectSheet />));
    fireEvent.click(await screen.findByRole('button', { name: /^Mira/ }));
    expect(here()).toEqual({ at: 'resident', slug: 'mira', tab: 'chat', path: '' });
    cleanup();
    startAt('#/house/records/doc/threads/x.md');
    render(frame({ id: 'house', slug: 'house', name: 'The house', kind: 'house' }, <SubjectSheet />));
    fireEvent.click(await screen.findByRole('button', { name: /^The house/ }));
    expect(here()).toEqual({ at: 'house', tab: 'chat', path: '' });
    cleanup();
    startAt('#/work/task/9');
    render(frame({ id: 'work', slug: 'work', name: 'Work', kind: 'work' }, <SubjectSheet />));
    fireEvent.click(await screen.findByRole('button', { name: /^Work/ }));
    expect(here()).toEqual({ at: 'work', path: '' });
  });
});

/**
 * A tab with a section in its address, as Time's Rhythm and Chat's Mail
 * are (client#31), a mark kept in its own state, and a draft.
 */
function Sections({ tab, path }: { tab: Tab; path: string }) {
  const { go } = useNav();
  const [marked, setMarked] = useState(false);
  const [draft, setDraft] = useDraft(draftKey('r1', 'test', tab));
  return (
    <div>
      <p>
        {tab}: {timeView(path)} at {path || 'root'}
        {marked ? ' · marked' : ''}
      </p>
      <button type="button" onClick={() => go({ tab, path: 'rhythm' })}>
        {tab} rhythm
      </button>
      <button type="button" onClick={() => setMarked(true)}>
        {tab} mark
      </button>
      <textarea aria-label={`${tab} draft`} value={draft} onChange={(e) => setDraft(e.target.value)} />
    </div>
  );
}

const shell = () => frame(MIRA, <Shell residentId="r1" residentName="Mira" waiting={0} onReconnect={() => undefined} renderTab={(tab, path) => <Sections tab={tab} path={path} />} />);
const tabButton = (name: string) => screen.getByRole('button', { name: new RegExp(`^${name}$`) });

describe('bug 2: the tab you are on, tapped again', () => {
  it('goes to the root from a section kept in the address (client#31)', async () => {
    startAt('#/r/mira/time');
    render(shell());
    fireEvent.click(screen.getByRole('button', { name: 'time rhythm' }));
    await waitFor(() => expect(here()).toEqual({ at: 'resident', slug: 'mira', tab: 'time', path: 'rhythm' }));
    expect(screen.getByText('time: rhythm at rhythm')).toBeTruthy();
    fireEvent.click(tabButton('Time'));
    await waitFor(() => expect(screen.getByText('time: calendar at root')).toBeTruthy());
    expect(here()).toEqual({ at: 'resident', slug: 'mira', tab: 'time', path: '' });
  });

  it('keeps what was typed: no remount, and a draft outlives the screen (client#31)', async () => {
    startAt('#/r/mira/chat/mail');
    render(shell());
    fireEvent.change(screen.getByLabelText('chat draft'), { target: { value: 'half a thought' } });
    fireEvent.click(tabButton('Chat'));
    await waitFor(() => expect(here()).toEqual({ at: 'resident', slug: 'mira', tab: 'chat', path: '' }));
    expect((screen.getByLabelText('chat draft') as HTMLTextAreaElement).value).toBe('half a thought');
    // Gone and back, as a subject switch unmounts her workspace.
    cleanup();
    render(shell());
    expect((screen.getByLabelText('chat draft') as HTMLTextAreaElement).value).toBe('half a thought');
  });

  it('steps back out of a section with the browser’s Back, and in again with Forward', async () => {
    startAt('#/r/mira/time');
    render(shell());
    fireEvent.click(screen.getByRole('button', { name: 'time rhythm' }));
    await waitFor(() => expect(here()).toEqual({ at: 'resident', slug: 'mira', tab: 'time', path: 'rhythm' }));
    act(() => window.history.back());
    await waitFor(() => expect(screen.getByText('time: calendar at root')).toBeTruthy());
    act(() => window.history.forward());
    await waitFor(() => expect(screen.getByText('time: rhythm at rhythm')).toBeTruthy());
  });

  it('goes back to the tab’s root from a page under it', async () => {
    startAt('#/r/mira/time/day/2026-11-09');
    render(shell());
    expect(screen.getByText('time: calendar at day/2026-11-09')).toBeTruthy();
    fireEvent.click(tabButton('Time'));
    await waitFor(() => expect(here()).toEqual({ at: 'resident', slug: 'mira', tab: 'time', path: '' }));
    expect(screen.getByText('time: calendar at root')).toBeTruthy();
  });

  it('keeps another tab where it was, its state too, when you switch to it and back', async () => {
    startAt('#/r/mira/records/doc/a.md');
    render(shell());
    fireEvent.click(screen.getByRole('button', { name: 'records mark' }));
    fireEvent.click(tabButton('Chat'));
    await waitFor(() => expect(here()).toEqual({ at: 'resident', slug: 'mira', tab: 'chat', path: '' }));
    fireEvent.click(tabButton('Records'));
    await waitFor(() => expect(here()).toEqual({ at: 'resident', slug: 'mira', tab: 'records', path: 'doc/a.md' }));
    expect(screen.getByText('records: calendar at doc/a.md · marked')).toBeTruthy();
  });
});

/** Her layout's theme, as she was shown before the move. */
function Hers() {
  useResidentTheme('r1');
  return null;
}

describe('bug 3: Work and the house are not hers', () => {
  it('Work wears the house’s look and its own header, not the resident’s', async () => {
    installApi({ theme: { seeds: HERS } as never, unread: { residents: [], house: null } });
    startAt('#/r/mira/chat');
    render(frame(MIRA, <Hers />));
    await waitFor(() => expect(useShell.getState().seeds).toEqual(HERS));
    cleanup();
    startAt('#/work');
    await act(async () => {
      render(frame({ id: 'work', slug: 'work', name: 'Work', kind: 'work' }, <WorkHome />));
    });
    expect(useShell.getState().seeds).toEqual(DEFAULT_SEEDS);
    expect(screen.getByRole('button', { name: 'Work, choose a subject' })).toBeTruthy();
    expect(screen.queryByRole('button', { name: /Mira/ })).toBeNull();
    // Work has no tabs of hers under it.
    expect(screen.queryByRole('navigation', { name: 'Sections' })).toBeNull();
  });

  it('the house wears its own look and header, not the resident’s', async () => {
    installApi({ theme: { seeds: HERS } as never, unread: { residents: [], house: null } });
    startAt('#/r/mira/chat');
    render(frame(MIRA, <Hers />));
    await waitFor(() => expect(useShell.getState().seeds).toEqual(HERS));
    cleanup();
    startAt('#/house/chat');
    await act(async () => {
      render(frame({ id: 'house', slug: 'house', name: 'The house', kind: 'house' }, <HouseHome />));
    });
    expect(useShell.getState().seeds).toEqual(DEFAULT_SEEDS);
    expect(screen.getByRole('button', { name: 'The house, choose a subject' })).toBeTruthy();
    expect(screen.getByRole('navigation', { name: 'Sections' }).textContent).toContain('Charter');
  });
});
