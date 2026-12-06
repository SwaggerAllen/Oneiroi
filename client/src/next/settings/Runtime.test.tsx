import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import { notAnthropic, onPlatform, runnerNeverHeard, runnerOffline, runtime } from '../shell/runnerData';
import { SubjectContext } from '../state/resident';
import { Runtime } from './Runtime';

function card() {
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>
        <Runtime />
      </SubjectContext.Provider>
    </QueryClientProvider>,
  );
}

describe('where her turns run (brain#154, #158)', () => {
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it('moves her turns to the runner, keeping her backend and offline setting', async () => {
    vi.spyOn(api, 'runtime').mockResolvedValue(onPlatform);
    const set = vi.spyOn(api, 'setRuntime').mockResolvedValue(runtime());
    card();
    fireEvent.click(await screen.findByRole('radio', { name: 'The runner on your computer' }));
    await waitFor(() => expect(set).toHaveBeenCalledWith('r1', { runtime: 'runner', backend: 'claude-code', offline: 'dont_accept' }));
    expect(await screen.findByText(/her chat takes no messages and her turns wait/)).toBeTruthy();
  });

  it('offers only two offline settings, and sets fall back', async () => {
    vi.spyOn(api, 'runtime').mockResolvedValue(runnerOffline);
    const set = vi.spyOn(api, 'setRuntime').mockResolvedValue({ ...runnerOffline, offline: 'fall_back' });
    card();
    const group = await screen.findByRole('group', { name: 'While the runner is offline' });
    const radios = group.querySelectorAll('input[type="radio"]');
    expect(radios).toHaveLength(2);
    expect(screen.getByText(/Runner offline since/)).toBeTruthy();
    fireEvent.click(screen.getByLabelText(/Fall back to the platform/));
    await waitFor(() => expect(set).toHaveBeenCalledWith('r1', { runtime: 'runner', backend: 'claude-code', offline: 'fall_back' }));
  });

  it("says why the runner can't run her model, and offers it not", async () => {
    vi.spyOn(api, 'runtime').mockResolvedValue(notAnthropic);
    card();
    expect(await screen.findByText(/isn't Anthropic's/)).toBeTruthy();
    expect((screen.getByRole('radio', { name: 'The runner on your computer' }) as HTMLButtonElement).disabled).toBe(true);
  });

  it('with no runner heard from yet, points to the card on your computer', async () => {
    vi.spyOn(api, 'runtime').mockResolvedValue(runnerNeverHeard);
    card();
    expect(await screen.findByText(/set it up under "On your computer" above/)).toBeTruthy();
  });

  it('shows nothing to anyone but her witness', async () => {
    const read = vi.spyOn(api, 'runtime').mockRejectedValue(new Error('403'));
    const { container } = card();
    await waitFor(() => expect(read).toHaveBeenCalled());
    expect(container.textContent).toBe('');
  });
});
