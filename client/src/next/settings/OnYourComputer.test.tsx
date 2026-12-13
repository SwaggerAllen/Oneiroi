import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api, RequestFailed } from '../../api/client';
import { SubjectContext } from '../state/resident';
import { codersApi, OnYourComputer, type Coders } from './OnYourComputer';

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

  it("makes each runtime of her coder its own token, coder-<runtime> as brain, and gives the coder's command with its runtime and role (dioscuri#16)", async () => {
    vi.spyOn(api, 'adapters').mockResolvedValue([]);
    vi.spyOn(codersApi, 'read').mockRejectedValue(new RequestFailed(404, null));
    const register = vi.spyOn(api, 'registerAdapter').mockResolvedValue({ adapter: 'coder-codex', role: 'brain', token: 'tok-code' });
    card('wren', 'r9');
    const codex = await screen.findByRole('region', { name: 'Codex' });
    expect(within(screen.getByRole('region', { name: 'Her coder' })).getByRole('region', { name: 'Claude Code' })).toBeTruthy();
    fireEvent.click(within(codex).getByRole('button', { name: 'Set up Codex' }));
    await waitFor(() => expect(register).toHaveBeenCalledWith('r9', 'coder-codex', 'brain'));
    const command = within(codex).getByLabelText('Codex command').textContent ?? '';
    // None set up yet: the first coder set up is her primary.
    expect(command).toBe(`bash <(curl -fsSL ${window.location.origin}/setup.sh) coder --slug wren --resident r9 --runtime codex --role primary`);
    expect(command).not.toContain('tok-code');
    expect(within(codex).getByText(/clone the repositories it works on into its folder/)).toBeTruthy();
  });

  it("counts the old coding-agent adapter as Claude Code's, and gives the other runtime the secondary's role", async () => {
    vi.spyOn(api, 'adapters').mockResolvedValue([{ adapter: 'coding-agent', role: 'brain', registered_at: '2026-12-01T10:00:00Z', revoked_at: null }]);
    vi.spyOn(codersApi, 'read').mockRejectedValue(new RequestFailed(404, null));
    vi.spyOn(api, 'registerAdapter').mockResolvedValue({ adapter: 'coder-codex', role: 'brain', token: 'tok-x' });
    card('wren', 'r9');
    const claude = await screen.findByRole('region', { name: 'Claude Code' });
    expect(await within(claude).findByText(/Set up since 2026-12-01 \(as coding-agent, which becomes coder-claude-code with its token kept\)/)).toBeTruthy();
    expect(within(claude).getByRole('button', { name: 'Set up Claude Code again' })).toBeTruthy();
    const codex = screen.getByRole('region', { name: 'Codex' });
    fireEvent.click(within(codex).getByRole('button', { name: 'Set up Codex' }));
    expect((await within(codex).findByLabelText('Codex command')).textContent).toMatch(/ --runtime codex --role secondary$/);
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

const coders: Coders = { primary: 'claude-code', secondaries: ['codex'], fallback: true, cap: 4, set: false, attached: ['claude-code'], limited: [], running: 0 };

// Her coder's roles (sunna#218; contract §4.2), the witness's alone.
describe("her coder's roles (sunna#218)", () => {
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  const roles = async (read: Coders) => {
    vi.spyOn(api, 'adapters').mockResolvedValue([]);
    vi.spyOn(codersApi, 'read').mockResolvedValue(read);
    card('wren', 'r9');
    return screen.findByRole('group', { name: "Her coder's roles" });
  };

  it('says the roles follow registration order until he sets them, and which runtimes are attached and how many runs go', async () => {
    const box = await roles(coders);
    expect(within(box).getByText(/the roles follow registration order/)).toBeTruthy();
    expect(within(box).getByText('Attached: Claude Code · no delegated runs going')).toBeTruthy();
    expect((within(box).getByLabelText('Primary') as HTMLSelectElement).value).toBe('claude-code');
    expect((within(box).getByLabelText('Secondary') as HTMLSelectElement).value).toBe('codex');
    expect((within(box).getByRole('checkbox') as HTMLInputElement).checked).toBe(true);
  });

  it('saves the whole record and says what it holds', async () => {
    const set = vi.spyOn(codersApi, 'set').mockResolvedValue({ ...coders, primary: 'codex', secondaries: [], fallback: false, cap: 6, set: true });
    const box = await roles({ ...coders, set: true, running: 2, attached: ['claude-code', 'codex'] });
    expect(within(box).queryByText(/registration order/)).toBeNull();
    expect(within(box).getByText('Attached: Claude Code, Codex · 2 delegated runs going')).toBeTruthy();
    fireEvent.change(within(box).getByLabelText('Primary'), { target: { value: 'codex' } });
    // The secondary can never be the primary: choosing Codex primary leaves none until another is chosen.
    expect((within(box).getByLabelText('Secondary') as HTMLSelectElement).value).toBe('');
    fireEvent.click(within(box).getByRole('checkbox'));
    fireEvent.change(within(box).getByLabelText(/Secondary runs at once/), { target: { value: '6' } });
    fireEvent.click(within(box).getByRole('button', { name: 'Save the roles' }));
    await waitFor(() => expect(set).toHaveBeenCalledWith('r9', { primary: 'codex', secondaries: [], fallback: false, cap: 6 }));
    expect(await screen.findByText('Codex primary, no secondary; automatic fallback off; at most 6 secondary runs at once.')).toBeTruthy();
  });

  it('holds a cap outside 1 to 16 back, and shows a refused save in its meaning', async () => {
    const set = vi.spyOn(codersApi, 'set').mockRejectedValue(new RequestFailed(422, { kind: 'agathos_daimon_coders_invalid', meaning: 'The secondary must differ from the primary.', request_id: 'x' }));
    const box = await roles(coders);
    const cap = within(box).getByLabelText(/Secondary runs at once/);
    fireEvent.change(cap, { target: { value: '17' } });
    expect(within(box).getByText('The cap is a whole number from 1 to 16.')).toBeTruthy();
    expect((within(box).getByRole('button', { name: 'Save the roles' }) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(cap, { target: { value: '3' } });
    fireEvent.click(within(box).getByRole('button', { name: 'Save the roles' }));
    await waitFor(() => expect(set).toHaveBeenCalled());
    expect(await within(box).findByText('The secondary must differ from the primary.')).toBeTruthy();
  });

  it('lists each limited secondary with its reset or none given, and clears one', async () => {
    const clear = vi.spyOn(codersApi, 'clearLimit').mockResolvedValue(coders);
    const box = await roles({
      ...coders,
      limited: [
        { runtime: 'codex', reset: null, since: '2026-12-13T09:00:00Z', delegation_id: 'd-1' },
        { runtime: 'claude-code', reset: '2026-12-13T20:00:00Z', since: '2026-12-13T08:00:00Z', delegation_id: 'd-2' },
      ],
    });
    // The read after the clear is the server's, as the clear left it.
    vi.mocked(codersApi.read).mockResolvedValue(coders);
    const codex = within(box).getByLabelText('Codex limited');
    expect(within(codex).getByText(/^Codex is limited since .+; no reset given\.$/)).toBeTruthy();
    expect(within(within(box).getByLabelText('Claude Code limited')).getByText(/; resets .+\.$/)).toBeTruthy();
    fireEvent.click(within(codex).getByRole('button', { name: 'Clear limit' }));
    await waitFor(() => expect(clear).toHaveBeenCalledWith('r9', 'codex'));
    await waitFor(() => expect(within(box).queryByLabelText('Codex limited')).toBeNull());
  });

  it('shows no roles when the read is refused', async () => {
    vi.spyOn(api, 'adapters').mockResolvedValue([]);
    vi.spyOn(codersApi, 'read').mockRejectedValue(new RequestFailed(404, null));
    card('wren', 'r9');
    await screen.findByRole('region', { name: 'Her coder' });
    await new Promise((r) => setTimeout(r, 10));
    expect(screen.queryByRole('group', { name: "Her coder's roles" })).toBeNull();
  });

  it('reads, saves and clears through the coders routes', async () => {
    const fetched = vi.spyOn(globalThis, 'fetch').mockImplementation(() => Promise.resolve(new Response(JSON.stringify(coders), { status: 200 })));
    await codersApi.read('r9');
    await codersApi.set('r9', { primary: 'codex', secondaries: ['claude-code'], fallback: true, cap: 2 });
    await codersApi.clearLimit('r9', 'codex');
    expect(fetched.mock.calls.map(([path, init]) => [path, init?.method, init?.body ?? null])).toEqual([
      ['/v1/residents/r9/coders', 'GET', null],
      ['/v1/residents/r9/coders', 'PUT', JSON.stringify({ primary: 'codex', secondaries: ['claude-code'], fallback: true, cap: 2 })],
      ['/v1/residents/r9/coders/clear-limit', 'POST', JSON.stringify({ runtime: 'codex' })],
    ]);
    fetched.mockResolvedValueOnce(new Response(JSON.stringify({ error: { kind: 'agathos_daimon_coders_invalid', meaning: 'No.', request_id: 'x' } }), { status: 422 }));
    await expect(codersApi.set('r9', { primary: 'codex', secondaries: ['codex'], fallback: true, cap: 2 })).rejects.toMatchObject({ status: 422, message: 'No.' });
  });
});
