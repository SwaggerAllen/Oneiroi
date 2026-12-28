import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { installApi, fail, type ApiMocks } from '../../stories/mockApi';
import { api } from '../../api/client';
import { Routed } from '../state/Routed';
import { SubjectContext, type Subject } from '../state/resident';
import { ActivityPlugins } from './Plugins';
import { pluggedOverview, pluginApi, residentOverview } from './pluginStoryData';
import { housePlugins } from './storyData';
import { QueueSpaceContext, queueKey } from './queueSpace';
import { HOUSE_SPACE } from './space';

// The household's activity plugins in Setting up (sunna/queue#34).

const WORK: Subject = { id: 'work', slug: 'work', name: 'Work', kind: 'work' };

function mount(node: ReactNode, mocks: ApiMocks = {}) {
  installApi({ ...pluginApi, ...mocks });
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <Routed>
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={WORK}><QueueSpaceContext.Provider value={{ space: HOUSE_SPACE, api, key: queueKey(HOUSE_SPACE) }}>{node}</QueueSpaceContext.Provider></SubjectContext.Provider>
      </QueryClientProvider>
    </Routed>,
  );
}

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});


const enabled = { plugins: housePlugins.plugins.map((p) => (p.key === 'influencer' ? { ...p, state: 'enabled' as const, needs: p.needs.map((n) => ({ ...n, met: true })) } : p)) };

describe('the activity plugins (sunna/queue#34)', () => {
  it("A10: influencer lists as conditional with both requirements named, and enabling it is refused naming the missing one", async () => {
    mount(<ActivityPlugins overview={pluggedOverview} />, { enableActivityPlugin: fail(422, 'influencer needs your attested subscription to the community list first.') });
    const p = await screen.findByLabelText('Plugin influencer');
    expect(within(p).getByText(/influencer v1 · conditional/)).toBeTruthy();
    const needs = within(p).getByRole('list', { name: 'What influencer still needs' });
    expect(within(needs).getAllByRole('listitem').map((li) => li.textContent)).toEqual(['Still needs: your attested subscription to the community list', 'Still needs: the mask attested']);
    fireEvent.change(within(p).getByRole('combobox'), { target: { value: 'resident:r1' } });
    fireEvent.change(within(p).getByLabelText('Note'), { target: { value: 'for the community' } });
    fireEvent.click(within(p).getByRole('button', { name: 'Enable' }));
    expect(await within(p).findByText(/influencer needs your attested subscription to the community list first\./)).toBeTruthy();
  });

  it("A57: disabling is refused while a schedule names a template holding its activities, the refusal said as the server words it", async () => {
    mount(<ActivityPlugins overview={pluggedOverview} />, {
      activityPlugins: enabled,
      disableActivityPlugin: fail(422, 'the schedule community names influencer-day, which holds influencer.pass: remove the schedule or point it at another template first.'),
    });
    const p = await screen.findByLabelText('Plugin influencer');
    fireEvent.change(within(p).getByLabelText('Note'), { target: { value: 'pausing it' } });
    fireEvent.click(within(p).getByRole('button', { name: 'Disable' }));
    expect(await within(p).findByText(/the schedule community names influencer-day, which holds influencer\.pass/)).toBeTruthy();
  });

  it('sends Enable with what it asks, and offers no Enable or Disable on a built-in', async () => {
    const enableActivityPlugin = vi.fn((_key: string, _note: string, _asks?: Record<string, string>) => ({ ok: true as const }));
    mount(<ActivityPlugins overview={pluggedOverview} />, { activityPlugins: { plugins: housePlugins.plugins.map((p) => ({ ...p, state: p.builtin ? p.state : ('available' as const), needs: [] })) }, enableActivityPlugin });
    const p = await screen.findByLabelText('Plugin influencer');
    const button = within(p).getByRole<HTMLButtonElement>('button', { name: 'Enable' });
    fireEvent.change(within(p).getByLabelText('Note'), { target: { value: 'for the community' } });
    expect(button.disabled).toBe(true);
    fireEvent.change(within(p).getByRole('combobox'), { target: { value: 'resident:r1' } });
    fireEvent.click(button);
    await waitFor(() => expect(enableActivityPlugin).toHaveBeenCalledWith('influencer', 'for the community', { bound_resident: 'resident:r1' }));
    const queue = screen.getByLabelText('Plugin queue');
    expect(within(queue).queryByRole('button')).toBeNull();
  });

  it('lists the plugins to a resident with no Enable or Disable', async () => {
    mount(<ActivityPlugins overview={residentOverview} />);
    const p = await screen.findByLabelText('Plugin influencer');
    expect(within(p).queryByRole('button')).toBeNull();
  });
});
