import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import { SubjectContext } from '../state/resident';
import { OnYourComputer } from './OnYourComputer';

function card(slug: string, id: string) {
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={{ id, slug, name: 'Wren' }}>
        <OnYourComputer />
      </SubjectContext.Provider>
    </QueryClientProvider>,
  );
}

describe('on your computer (dioscuri#8, dioscuri#13)', () => {
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it('is titled for either machine, says the command works under WSL2, and names neither where to run it', async () => {
    vi.spyOn(api, 'adapters').mockResolvedValue([]);
    vi.spyOn(api, 'registerAdapter').mockResolvedValue({ adapter: 'writing-room', role: 'brain', token: 'tok-1' });
    card('wren', 'r9');
    expect(await screen.findByRole('heading', { name: 'On your computer' })).toBeTruthy();
    expect(screen.getByText('The same command works on a Mac and in a WSL2 shell on Windows.')).toBeTruthy();
    const room = await screen.findByRole('region', { name: 'Writing room' });
    fireEvent.click(within(room).getByRole('button', { name: 'Set up the writing room' }));
    expect(await within(room).findByText('2. Run this in a terminal, and paste the token when it asks:')).toBeTruthy();
    expect(screen.queryByText(/your Mac|Terminal on/)).toBeNull();
  });

  it('makes the writing room its token and gives the one command, her slug and id in it and never the token', async () => {
    vi.spyOn(api, 'adapters').mockResolvedValue([]);
    const register = vi.spyOn(api, 'registerAdapter').mockResolvedValue({ adapter: 'writing-room', role: 'brain', token: 'tok-123' });
    card('wren', 'r9');
    const room = await screen.findByRole('region', { name: 'Writing room' });
    fireEvent.click(within(room).getByRole('button', { name: 'Set up the writing room' }));
    await waitFor(() => expect(register).toHaveBeenCalledWith('r9', 'writing-room', 'brain'));
    expect(within(room).getByLabelText('Writing room token').textContent).toBe('tok-123');
    const command = within(room).getByLabelText('Writing room command').textContent ?? '';
    expect(command).toBe(`bash <(curl -fsSL ${window.location.origin}/setup.sh) writer --slug wren --resident r9`);
    expect(command).not.toContain('tok-123');
  });

  it("makes the coding agent its own token, coding-agent as brain, and gives the coder's command (dioscuri#15)", async () => {
    vi.spyOn(api, 'adapters').mockResolvedValue([]);
    const register = vi.spyOn(api, 'registerAdapter').mockResolvedValue({ adapter: 'coding-agent', role: 'brain', token: 'tok-code' });
    card('wren', 'r9');
    const coder = await screen.findByRole('region', { name: 'Coding agent' });
    fireEvent.click(within(coder).getByRole('button', { name: 'Set up the coding agent' }));
    await waitFor(() => expect(register).toHaveBeenCalledWith('r9', 'coding-agent', 'brain'));
    const command = within(coder).getByLabelText('Coding agent command').textContent ?? '';
    expect(command).toBe(`bash <(curl -fsSL ${window.location.origin}/setup.sh) coder --slug wren --resident r9`);
    expect(command).not.toContain('tok-code');
    expect(within(coder).getByText(/clone the repositories it works on into its folder/)).toBeTruthy();
  });

  it("makes the runner its own token, of the runner's role, and gives the runner's command (dioscuri#12)", async () => {
    vi.spyOn(api, 'adapters').mockResolvedValue([]);
    const register = vi.spyOn(api, 'registerAdapter').mockResolvedValue({ adapter: 'runner', role: 'runner', token: 'tok-run' });
    card('wren', 'r9');
    const runner = await screen.findByRole('region', { name: 'Runner' });
    fireEvent.click(within(runner).getByRole('button', { name: 'Set up the runner' }));
    await waitFor(() => expect(register).toHaveBeenCalledWith('r9', 'runner', 'runner'));
    const command = within(runner).getByLabelText('Runner command').textContent ?? '';
    expect(command).toBe(`bash <(curl -fsSL ${window.location.origin}/setup.sh) runner --slug wren --resident r9`);
    expect(command).not.toContain('tok-run');
    expect(within(runner).getByText(/sign in to Claude once in its own configuration/)).toBeTruthy();
  });

  it("the reader's command carries her handle; one already set up says so and offers to set it up again", async () => {
    vi.spyOn(api, 'adapters').mockResolvedValue([{ adapter: 'scrape', role: 'reader', registered_at: '2026-11-04T10:00:00Z', revoked_at: null }]);
    const register = vi.spyOn(api, 'registerAdapter').mockResolvedValue({ adapter: 'scrape', role: 'reader', token: 'tok-r' });
    card('wren', 'r9');
    const reader = await screen.findByRole('region', { name: 'Reader' });
    expect(await within(reader).findByText(/Set up since/)).toBeTruthy();
    fireEvent.change(within(reader).getByLabelText("Wren's Substack handle (optional)"), { target: { value: 'wrenwrites' } });
    fireEvent.click(within(reader).getByRole('button', { name: 'Set up the reader again' }));
    await waitFor(() => expect(register).toHaveBeenCalledWith('r9', 'scrape', 'reader'));
    expect(within(reader).getByLabelText('Reader command').textContent).toContain("reader --slug wren --resident r9 --substack 'wrenwrites'");
  });
});
