import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import { Sessions } from './Sessions';
import { schedule, session } from './storyData';

afterEach(() => (cleanup(), vi.restoreAllMocks()));

// kumbukumbu#136, sunna#169: two work runs live at once are two
// conversations, each its own row running now, titled for its task.
describe('sessions running now', () => {
  it('lists two live work runs as two sessions running now', async () => {
    const now = new Date().toISOString();
    const run = (key: string, task: number) => ({ ...session, key, kind: 'work', title: `Work · #${task}`, label: `#${task} · ${task}.1`, turns: 3, last_turn_at: now });
    vi.spyOn(api, 'sessions').mockResolvedValue([run('w-23', 23), run('w-27', 27)]);
    vi.spyOn(api, 'schedule').mockResolvedValue(schedule(false));
    render(
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <Sessions residentId="r1" onConversation={() => {}} />
      </QueryClientProvider>,
    );
    expect(await screen.findByText(/Work · #23/)).toBeTruthy();
    expect(screen.getByText(/Work · #27/)).toBeTruthy();
    expect(screen.getByText('No other conversations today.')).toBeTruthy();
  });
});
