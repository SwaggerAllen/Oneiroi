import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { useNavMemory, usePagePath } from '../state/nav';
import { SubjectContext } from '../state/resident';
import { pathHere, startAt } from '../state/testing';
import { SuccessionTabs } from './Tabs';

// Her succession's bars keep their tabs as every bottom bar does (the
// witness, 2026-12-11: "any place we use the bottom nav gets that treatment").

function Bar() {
  return <SuccessionTabs path={usePagePath()} />;
}

function mount(path: string) {
  startAt(`#/r/lily/succession/${path}`);
  render(
    <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
      <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>
        <Bar />
      </SubjectContext.Provider>
    </QueryClientProvider>,
  );
}

const tab = (bar: string, name: string) => within(screen.getByRole('navigation', { name: bar })).getByRole('button', { name: new RegExp(`^${name}`) });

beforeEach(() => useNavMemory.setState(useNavMemory.getInitialState(), true));
afterEach(cleanup);

describe("her workspace's bar", () => {
  it('opens a tab where it was left, and the tab you are on at its root', async () => {
    mount('workspace/records/doc/shared/lily/SOUL.md');
    const bar = "Her succession's workspace";
    expect(tab(bar, 'Records').getAttribute('aria-current')).toBe('page');
    fireEvent.click(tab(bar, 'Work'));
    await waitFor(() => expect(pathHere()).toBe('workspace/work'));
    fireEvent.click(tab(bar, 'Records'));
    await waitFor(() => expect(pathHere()).toBe('workspace/records/doc/shared/lily/SOUL.md'));
    fireEvent.click(tab(bar, 'Records'));
    await waitFor(() => expect(pathHere()).toBe('workspace/records'));
  });

  it("keeps its Work's task page and the backlog's query", async () => {
    mount('workspace/work?who=witness%3Aa1');
    const bar = "Her succession's workspace";
    fireEvent.click(tab(bar, 'Posts'));
    await waitFor(() => expect(pathHere()).toBe('workspace'));
    fireEvent.click(tab(bar, 'Work'));
    await waitFor(() => expect(window.location.hash).toBe('#/r/lily/succession/workspace/work?who=witness%3Aa1'));
  });
});

describe("deliberation's bar", () => {
  it('opens each tab where it was left', async () => {
    mount('deliberation/panel');
    fireEvent.click(tab('Deliberation', 'Thread'));
    await waitFor(() => expect(pathHere()).toBe('deliberation/thread'));
    fireEvent.click(tab('Deliberation', 'Panel'));
    await waitFor(() => expect(pathHere()).toBe('deliberation/panel'));
  });
});
