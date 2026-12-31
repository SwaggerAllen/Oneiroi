import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { installApi, type ApiMocks } from '../../stories/mockApi';
import { WorkHome } from '../App';
import { useNavMemory } from '../state/nav';
import { SubjectContext, type Subject } from '../state/resident';
import { useShell } from '../state/store';
import { startAt } from '../state/testing';
import { backlog, overview, queueApi, docContext } from './storyData';
import { BACKLOG_NOTE } from './queueText';
import type { QueueOverview } from '../../api/types';

window.matchMedia ??= (query: string) =>
  ({ matches: false, media: query, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList;
Element.prototype.animate ??= () => ({ finished: Promise.resolve(), cancel: () => undefined, onfinish: null }) as unknown as Animation;

const WORK: Subject = { id: 'work', slug: 'work', name: 'Work', kind: 'work' };
function frame(subject: Subject, children: ReactNode) {
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return (
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={subject}>{children}</SubjectContext.Provider>
    </QueryClientProvider>
  );
}

const residents = [{ id: 'r1', name: 'Mira', slug: 'mira', state: 'awake' }] as never;

function mount(at: string, mocks: ApiMocks = {}) {
  installApi({ ...queueApi, queue: house, residents, ...mocks });
  startAt(at);
  return render(frame(WORK, <WorkHome />));
}

const workBar = () => screen.getByRole('navigation', { name: 'Work' });
const tab = (name: string) => within(workBar()).getByRole('button', { name: new RegExp(`^${name}`) });

beforeEach(() => {
  useShell.setState(useShell.getInitialState(), true);
  useNavMemory.setState(useNavMemory.getInitialState(), true);
});
afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

const house: QueueOverview = {
  ...overview,
  projects: [...overview.projects, { ...overview.projects[0], slug: 'ui', name: 'UI' }],
  labels: { bug: {}, ops: {} },
  templates: [{ ...overview.templates[0], name: 'doc-to-pr' }],
  starters: overview.templates,
};
const row = () => screen.getByRole('navigation', { name: 'Backlog' });
const button = (name: string) => screen.findByRole('button', { name });
const press = async (name: string) => fireEvent.click(await button(name));
const at = (path: string) => waitFor(() => expect(window.location.hash).toBe('#/work' + path));
const select = async (name: string, path: string) => {
  await screen.findByRole('navigation', { name: 'Backlog' });
  fireEvent.click(within(row()).getByRole('button', { name: new RegExp('^' + name) }));
  await at(path);
  expect(tab('Backlog').getAttribute('aria-current')).toBe('page');
};
const project = '?project=ui';
const historyUi = '/history' + project;
const reload = () => {
  cleanup();
  useNavMemory.setState(useNavMemory.getInitialState(), true);
  mount(window.location.hash);
};

describe('Backlog tabs', () => {
  it('1 witness Queue keeps backfill last and moves the other cards', async () => {
    mount('#/work');
    await button('Triage · 0');
    expect(within(row()).getAllByRole('button').map(b => b.textContent)).toEqual(['Queue', 'Triage · 0', 'History', 'Templates']);
    expect((await button('Queue')).getAttribute('aria-current')).toBe('page');
    const task = await screen.findByRole('link', { name: 'On rivers' });
    expect(task.compareDocumentPosition(screen.getByText('Memory backfill')) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    expect(screen.queryByText(/^(Finished ·|Templates ·|Setting up the house queue|Activity plugins)/)).toBeNull();
    expect(screen.queryByRole('link', { name: /^Triage/ })).toBeNull();
    expect(screen.queryByRole('button', { name: '‹ Backlog' })).toBeNull();
  });

  it('keeps keyboard focus on the selected tab across routes', async () => {
    mount('#/work');
    const history = await button('History');
    history.focus();
    await select('History', '/history');
    expect(document.activeElement).toBe(await button('History'));
  });

  const workPage = () => screen.getByRole('region', { name: 'Work' });
  const scrollHistory = async () => {
    mount('#/work/history');
    await button('Queue');
    fireEvent.scroll(workPage(), { target: { scrollTop: 240 } });
  };

  it('opens Queue at the top after scrolling History', async () => {
    await scrollHistory();
    await select('Queue', '');
    expect(workPage().scrollTop).toBe(0);
  });

  it('restores History scroll after Chat then Backlog', async () => {
    await scrollHistory();
    fireEvent.click(tab('Chat'));
    await at('/chat');
    fireEvent.click(tab('Backlog'));
    await at('/history');
    expect(workPage().scrollTop).toBe(240);
  });

  it('keeps History scroll when a filter changes', async () => {
    await scrollHistory();
    fireEvent.change(screen.getByLabelText('Project'), { target: { value: 'ui' } });
    await at(historyUi);
    expect(workPage().scrollTop).toBe(240);
  });

  it('2 resident sees three tabs', async () => {
    mount('#/work', { queue: { ...house, me: 'resident:r1' } });
    await button('Queue');
    expect(within(row()).getAllByRole('button').map(b => b.textContent)).toEqual(['Queue', 'History', 'Templates']);
  });

  it('11 Templates drops filters and Queue restores them', async () => {
    mount('#/work' + project);
    await select('Templates', '/templates');
    expect(screen.queryByLabelText('Filters')).toBeNull();
    await select('Queue', project);
  });

  it('12 reload on Templates forgets filters', async () => {
    mount('#/work' + project);
    await select('Templates', '/templates');
    reload();
    await select('Queue', '');
  });

  it.each([historyUi, '/triage?all=true', '/templates', project])('14, 33 Backlog resets %s to Queue', async path => {
    mount('#/work' + path);
    await button('Queue');
    fireEvent.click(tab('Backlog'));
    await at('');
    expect((await button('Queue')).getAttribute('aria-current')).toBe('page');
  });

  it.each([historyUi, '/new?from=history%3Fproject%3Dui'])('15, 28 Chat then Backlog restores %s', async path => {
    mount('#/work' + path);
    fireEvent.click(tab('Chat'));
    await at('/chat');
    fireEvent.click(tab('Backlog'));
    await at(path);
    if (path.startsWith('/new')) {
      await press('‹ Back');
      await at(historyUi);
    }
  });

  it('16 History pushes and a filter replaces before browser Back', async () => {
    mount('#/work' + project);
    await select('History', historyUi);
    await press('Clear filters');
    await at('/history');
    window.history.back();
    await at(project);
  });

  it('22 unknown path selects Queue', async () => {
    mount('#/work/spin-offs');
    expect((await button('Queue')).getAttribute('aria-current')).toBe('page');
    await button('New batch');
  });

  it('31 revisiting Triage truncates the stack but retains History filters', async () => {
    mount('#/work/triage');
    await select('History', '/history');
    fireEvent.change(screen.getByLabelText('Project'), { target: { value: 'ui' } });
    await at(historyUi);
    await select('Triage', '/triage');
    expect(useNavMemory.getState().stacks['/work|backlog']).not.toContain('history' + project);
    await select('Queue', project);
  });

  it('32 clearing filters also clears memory', async () => {
    mount('#/work' + project);
    await press('Clear filters');
    await at('');
    await select('Templates', '/templates');
    await select('History', '/history');
  });
});

const archive = (n: number) => {
  const tasks = Array.from({ length: n }, (_, i) => ({
    ...overview.tasks[0], number: i + 1, title: i ? 'Old ' + i : 'On rivers', closed: i ? null : 'Shipped',
    project: i === 1 ? 'oneiroi' : 'ui', labels: i === 2 ? [] : ['bug'], owner: i === 3 ? 'witness:a1' : 'resident:r1',
    status: i ? 'dropped' as const : 'complete' as const,
  }));
  const finished = tasks.map(({ number, status }) => ({
    ...backlog.finished[0], number, status, at: new Date(Date.UTC(2026, 11, 31 - number)).toISOString(), batch: 4, batch_deleted: true,
  }));
  return { queue: { ...house, tasks }, queueBacklog: { ...backlog, finished } };
};

describe('History', () => {
  it('4, 6 newest tasks only, with closed, dropped and deleted words', async () => {
    mount('#/work/history?who=resident%3Ar1', archive(2));
    const list = await screen.findByLabelText('Finished');
    expect(within(list).getAllByRole('link').map(a => a.textContent)).toEqual(['On rivers', 'Old 1']);
    expect(list.textContent).toContain('On rivers · Shipped · in Batch 4 (deleted)');
    expect(list.textContent).toContain('Old 1 (dropped)');
    expect(list.children).toHaveLength(3);
    expect(screen.getByLabelText('Filters').getAttribute('aria-describedby')).toBe(BACKLOG_NOTE);
    expect(document.getElementById(BACKLOG_NOTE)?.textContent).toBe('2 finished tasks match.');
    expect(screen.getByLabelText('Whose work')).toBeTruthy();
    expect(screen.queryByLabelText(/The house queue|Runs at once|Batch 1|Drag task|Needs Lily|Will come to Lily/)).toBeNull();
    expect(screen.queryByText(/New batch|Your move|Waiting on|Line status|Memory backfill/)).toBeNull();
  });

  it('5 Show more reveals 45 without a request', async () => {
    const data = archive(45);
    const read = vi.fn(() => data.queueBacklog);
    mount('#/work/history', { ...data, queueBacklog: read });
    const list = within(await screen.findByLabelText('Finished'));
    expect(list.getAllByRole('link')).toHaveLength(30);
    await press('Show more');
    expect(list.getAllByRole('link')).toHaveLength(45);
    expect(list.queryByRole('button')).toBeNull();
    expect(read).toHaveBeenCalledTimes(1);
  });

  it('7 empty and no match are distinct', async () => {
    mount('#/work/history', archive(0));
    await screen.findByText('Nothing has finished yet.');
    cleanup();
    mount('#/work/history?label=ops', archive(2));
    await screen.findByText('No finished task matches these filters.');
  });

  it('8, 34 title opens task with History and Work returns', async () => {
    mount('#/work' + historyUi, archive(1));
    for (const target of ['‹ History', 'Work']) {
      fireEvent.click(await screen.findByRole('link', { name: 'On rivers' }));
      await at('/task/1');
      const bar = within(await screen.findByRole('navigation', { name: 'Back' }));
      expect(bar.getByText('‹ History')).toBeTruthy();
      fireEvent.click(bar.getByText(target));
      await at(target === 'Work' ? '' : historyUi);
    }
  });

  it('9 carries owner, project and label through reload', async () => {
    const query = '?who=resident%3Ar1&project=ui&label=bug';
    mount('#/work' + query, archive(4));
    await select('History', '/history' + query);
    for (let i = 0; i < 2; i++) {
      if (i) {
        cleanup();
        useNavMemory.setState(useNavMemory.getInitialState(), true);
        mount(window.location.hash, archive(4));
      }
      const list = within(await screen.findByLabelText('Finished'));
      expect(list.getAllByRole('link').map(a => a.textContent)).toEqual(['On rivers']);
    }
  });

  it('10 Status hides Finished only on History and clears for Queue', async () => {
    mount('#/work?status=blocked', archive(1));
    await button('New batch');
    expect(screen.queryByText(/Finished tasks have/)).toBeNull();
    await select('History', '/history?status=blocked');
    await screen.findByText('Finished tasks have no current status; clear Status to see them.');
    expect(screen.queryByLabelText('Finished')).toBeNull();
    const status = screen.getByLabelText<HTMLSelectElement>('Status');
    expect(status.value).toBe('blocked');
    fireEvent.change(status, { target: { value: '' } });
    await screen.findByLabelText('Finished');
    expect(screen.getAllByText('1 finished task matches.').some(el => el.closest('[aria-live="polite"]'))).toBe(true);
    await select('Queue', '');
  });
});

describe('Templates', () => {
  it.each(['witness:a1', 'resident:r1'])('17, 18 templates, starters, setup and plugin permissions for %s', async me => {
    const witness = me.startsWith('witness');
    mount('#/work/templates', { queue: { ...house, me } });
    await screen.findByText(/^doc-to-pr:/);
    expect(screen.getByText(/essay: .*starter/)).toBeTruthy();
    expect(await button('A new template')).toBeTruthy();
    expect(!!screen.queryByText('Setting up the house queue')).toBe(witness);
    const plugin = await screen.findByLabelText('Plugin influencer');
    expect(!!within(plugin).queryByText('Enable')).toBe(witness);
    expect(!!screen.queryByRole('button', { name: 'Disable' })).toBe(witness);
  });

  it.each(['‹ Templates', 'Discard changes'])('19 editor returns to Templates via %s', async name => {
    mount('#/work/templates');
    fireEvent.click(await screen.findByText(/^doc-to-pr:/));
    await at('/template/doc-to-pr');
    await press(name);
    await at('/templates');
  });
});

describe('New task', () => {
  it.each([true, false])('20 depends only on templates even paused at capacity (%s)', async present => {
    mount('#/work', { queue: { ...house, templates: present ? house.templates : [], paused: true, parallel: { ...house.parallel!, m: 2, household_live: 2 } } });
    for (const [name, path] of [['Queue', ''], ['Triage', '/triage'], ['History', '/history'], ['Templates', '/templates']]) {
      await select(name, path);
      expect(screen.queryAllByRole('button', { name: 'New task' })).toHaveLength(present ? 1 : 0);
    }
  });

  it.each([
    [21, historyUi, '?from=history%3Fproject%3Dui'],
    [25, '?project=ui&label=bug&label=ops', '?from=%3Fproject%3Dui%26label%3Dbug%26label%3Dops'],
    [25, '', ''],
    [26, '/triage?all=true', '?from=triage%3Fall%3Dtrue'],
    [27, '/templates', '?from=templates'],
  ] as const)('%i opens from %s and returns with query', async (_, path, query) => {
    mount('#/work' + path);
    await press('New task');
    await at('/new' + query);
    await press('‹ Back');
    await at(path);
  });

  it.each(['', '?from=task%2F9', '?from=https%3A%2F%2Fexample.com', '?from='])('21, 29 Queue fallback for new%s', async query => {
    mount('#/work/new' + query);
    await press('‹ Back');
    await at('');
  });

  it('30 document start keeps citation and browser Back restores review', async () => {
    const citation = 'lily:design/x.md';
    const path = '/doc/' + citation + '?review=9.2';
    mount('#/work' + path, { documentContext: { ...docContext, tasks: [] } });
    await press('+ Start a task from this');
    await at('/new/' + citation);
    await screen.findByDisplayValue(citation);
    await press('‹ Back');
    await at(path);
  });

  it('30 document Back returns to Queue at the first app entry despite longer browser history', async () => {
    vi.spyOn(window.history, 'length', 'get').mockReturnValue(4);
    const back = vi.spyOn(window.history, 'back').mockImplementation(() => {});
    mount('#/work/new/lily:design/x.md');
    expect(window.history.state.idx).toBe(0);
    await press('‹ Back');
    expect(back).not.toHaveBeenCalled();
    await at('');
  });

  it('30 citation in a fresh window ignores from and returns to Queue', async () => {
    vi.spyOn(window.history, 'length', 'get').mockReturnValue(1);
    mount('#/work/new/lily:design/x.md?from=templates');
    await press('‹ Back');
    await at('');
  });
});

it('24 Queue drag and menu both arrange', async () => {
  const arrange = vi.fn(() => ({ ok: true as const, backlog }));
  mount('#/work', { queueArrange: arrange });
  const drag = await button('Drag task #3');
  drag.setPointerCapture = vi.fn();
  const target = await button('Drag task #1');
  const original = document.elementFromPoint;
  document.elementFromPoint = () => target;
  try {
    fireEvent.pointerDown(drag);
    fireEvent.pointerUp(drag);
  } finally {
    document.elementFromPoint = original;
  }
  await waitFor(() => expect(arrange).toHaveBeenCalledWith([{ batch: 1, tasks: [3, 1, 2], open: true }], backlog.revision));
  await press('Move task #3');
  const menu = screen.getByRole('button', { name: 'Move task #3' }).closest<HTMLElement>('[data-task]')!;
  fireEvent.click(within(menu).getByText('Top'));
  await waitFor(() => expect(arrange).toHaveBeenCalledTimes(2));
});
