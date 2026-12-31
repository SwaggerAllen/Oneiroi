import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { act, cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api, RequestFailed } from '../../api/client';
import { SubjectContext } from '../state/resident';
import type { Coders, CoderSettings, WorkLine } from '../../api/types';
import { settingsKey } from './logic';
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

  it("says what the writing room can't do and what it still can, as the platform holds it (dioscuri#23)", async () => {
    vi.spyOn(api, 'adapters').mockResolvedValue([]);
    card('wren', 'r9');
    const room = await screen.findByRole('region', { name: 'Writing room' });
    expect(
      within(room).getByText(
        "Claude Code with Wren's memory, for writing and research as she goes. It can't post, answer the public or the household's threads, or edit her identity files or her agreement. It can still write letters to housemates and her coder, and keep notes in her own records.",
      ),
    ).toBeTruthy();
    expect(within(room).queryByText(/Nothing in it can answer people/)).toBeNull();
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
    vi.spyOn(api, 'coders').mockRejectedValue(new RequestFailed(404, null));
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
    vi.spyOn(api, 'coders').mockRejectedValue(new RequestFailed(404, null));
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

const defaults: CoderSettings[] = [
  { runtime: 'claude-code', permissions: 'auto', primary_model: null, secondary_model: null, network: null, set_at: null, last_read: null, changed_since_read: false, fallbacks: [] },
  { runtime: 'codex', permissions: 'auto', primary_model: null, secondary_model: null, network: true, set_at: null, last_read: null, changed_since_read: false, fallbacks: [] },
];
const coders: Coders = { primary: 'claude-code', secondaries: ['codex'], fallback: true, cap: 4, set: false, attached: ['claude-code'], limited: [], running: 0, settings: defaults };

// Her coder's roles (sunna#218; contract §4.2), the witness's alone.
describe("her coder's roles (sunna#218)", () => {
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  const roles = async (read: Coders) => {
    vi.spyOn(api, 'adapters').mockResolvedValue([]);
    vi.spyOn(api, 'coders').mockResolvedValue(read);
    vi.spyOn(api, 'work').mockRejectedValue(new RequestFailed(404, null));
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
    const set = vi.spyOn(api, 'setCoders').mockResolvedValue({ ...coders, primary: 'codex', secondaries: [], fallback: false, cap: 6, set: true });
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
    const set = vi.spyOn(api, 'setCoders').mockRejectedValue(new RequestFailed(422, { kind: 'agathos_daimon_coders_invalid', meaning: 'The secondary must differ from the primary.', request_id: 'x' }));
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
    const clear = vi.spyOn(api, 'clearCoderLimit').mockResolvedValue(coders);
    const box = await roles({
      ...coders,
      limited: [
        { runtime: 'codex', reset: null, since: '2026-12-13T09:00:00Z', delegation_id: 'd-1' },
        { runtime: 'claude-code', reset: '2026-12-13T20:00:00Z', since: '2026-12-13T08:00:00Z', delegation_id: 'd-2' },
      ],
    });
    // The read after the clear is the server's, as the clear left it.
    vi.mocked(api.coders).mockResolvedValue(coders);
    const codex = within(box).getByLabelText('Codex limited');
    expect(within(codex).getByText(/^Codex is limited since .+; no reset given\.$/)).toBeTruthy();
    expect(within(within(box).getByLabelText('Claude Code limited')).getByText(/; resets .+\.$/)).toBeTruthy();
    fireEvent.click(within(codex).getByRole('button', { name: 'Clear limit' }));
    await waitFor(() => expect(clear).toHaveBeenCalledWith('r9', 'codex'));
    await waitFor(() => expect(within(box).queryByLabelText('Codex limited')).toBeNull());
  });

  it('shows no roles when the read is refused', async () => {
    vi.spyOn(api, 'adapters').mockResolvedValue([]);
    vi.spyOn(api, 'coders').mockRejectedValue(new RequestFailed(404, null));
    card('wren', 'r9');
    await screen.findByRole('region', { name: 'Her coder' });
    await new Promise((r) => setTimeout(r, 10));
    expect(screen.queryByRole('group', { name: "Her coder's roles" })).toBeNull();
  });

  it('reads, saves and clears through the coders routes', async () => {
    const fetched = vi.spyOn(globalThis, 'fetch').mockImplementation(() => Promise.resolve(new Response(JSON.stringify(coders), { status: 200 })));
    await api.coders('r9');
    await api.setCoders('r9', { primary: 'codex', secondaries: ['claude-code'], fallback: true, cap: 2 });
    await api.clearCoderLimit('r9', 'codex');
    expect(fetched.mock.calls.map(([path, init]) => [path, init?.method, init?.body ?? null])).toEqual([
      ['/v1/residents/r9/coders', 'GET', null],
      ['/v1/residents/r9/coders', 'PUT', JSON.stringify({ primary: 'codex', secondaries: ['claude-code'], fallback: true, cap: 2 })],
      ['/v1/residents/r9/coders/clear-limit', 'POST', JSON.stringify({ runtime: 'codex' })],
    ]);
    fetched.mockResolvedValueOnce(new Response(JSON.stringify({ error: { kind: 'agathos_daimon_coders_invalid', meaning: 'No.', request_id: 'x' } }), { status: 422 }));
    await expect(api.setCoders('r9', { primary: 'codex', secondaries: ['codex'], fallback: true, cap: 2 })).rejects.toMatchObject({ status: 422, message: 'No.' });
  });
});

// Her coder's settings (sunna#222), one set per runtime on its card, the witness's alone.
describe("her coder's settings (sunna#222)", () => {
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  const caps = { code: { cap: 4, count: 2, counted: ['120.8', '123.8'], waiting: [] }, docs: { cap: 3, count: 0, counted: [], waiting: [] }, words: 'code: 2 of 4 (120.8, 123.8); docs: 0 of 3' };

  const open = async (read: Coders, work: Partial<WorkLine> | null = null) => {
    vi.spyOn(api, 'adapters').mockResolvedValue([]);
    vi.spyOn(api, 'coders').mockResolvedValue(read);
    if (work) vi.spyOn(api, 'work').mockResolvedValue(work as WorkLine);
    else vi.spyOn(api, 'work').mockRejectedValue(new RequestFailed(404, null));
    card('wren', 'r9');
    return {
      claude: await screen.findByRole('group', { name: "Claude Code's settings" }),
      codex: screen.getByRole('group', { name: "Codex's settings" }),
    };
  };

  it('shows each runtime its settings on its own card, the defaults filled in: Auto, its own default model, and Codex network on', async () => {
    const { claude, codex } = await open(coders);
    expect(within(screen.getByRole('region', { name: 'Claude Code' })).getByRole('group', { name: "Claude Code's settings" })).toBe(claude);
    for (const card of [claude, codex]) expect(within(card).queryByRole('radio')).toBeNull();
    expect((within(claude).getByLabelText('Model for the primary') as HTMLSelectElement).value).toBe('');
    expect((within(claude).getByLabelText('Model for a secondary') as HTMLSelectElement).value).toBe('');
    expect(within(within(claude).getByLabelText('Model for the primary')).getByRole('option', { name: 'opus' })).toBeTruthy();
    expect(within(claude).getByText(/a change applies at the next start/)).toBeTruthy();
    expect(within(claude).getByText('Not read yet: its commands read these at their next start.')).toBeTruthy();
    expect((within(codex).getByLabelText('Network in the Codex sandbox') as HTMLSelectElement).value).toBe('on');
    // The card's old words are gone: nothing says Claude Code asks before each command.
    expect(screen.queryByText(/asks you before each command or edit/)).toBeNull();
  });

  it('puts the network setting on Codex alone', async () => {
    const { claude, codex } = await open(coders);
    expect(within(claude).queryByLabelText('Network in the Codex sandbox')).toBeNull();
    expect(within(codex).getByLabelText('Network in the Codex sandbox')).toBeTruthy();
  });

  it("saves the whole set to the runtime's route and says what its next start runs on", async () => {
    const after: Coders = { ...coders, settings: [defaults[0], { ...defaults[1], permissions: 'auto', primary_model: 'gpt-5.1-codex', network: false, changed_since_read: true }] };
    const set = vi.spyOn(api, 'setCoderSettings').mockResolvedValue(after);
    const { codex } = await open(coders);
    vi.mocked(api.coders).mockResolvedValue(after);
    fireEvent.change(within(codex).getByLabelText('Model for the primary'), { target: { value: '__other' } });
    fireEvent.change(within(codex).getByLabelText("Model for the primary: the model's name"), { target: { value: 'gpt-5.1-codex' } });
    fireEvent.change(within(codex).getByLabelText('Network in the Codex sandbox'), { target: { value: 'off' } });
    fireEvent.click(within(codex).getByRole('button', { name: "Save Codex's settings" }));
    await waitFor(() => expect(set).toHaveBeenCalledWith('r9', 'codex', { permissions: 'auto', primary_model: 'gpt-5.1-codex', secondary_model: null, network: false }));
    expect(
      await within(codex).findByText("Codex: permissions Auto; the primary's model gpt-5.1-codex; a secondary's model its own default; network in the sandbox off. It applies at the next start."),
    ).toBeTruthy();
    expect(await within(codex).findByText('Changed since the last read; applies at the next start.')).toBeTruthy();
  });

  it("sends Claude Code's set with no network, an alias as its model", async () => {
    const set = vi.spyOn(api, 'setCoderSettings').mockResolvedValue(coders);
    const { claude } = await open(coders);
    fireEvent.change(within(claude).getByLabelText('Model for a secondary'), { target: { value: 'haiku' } });
    fireEvent.click(within(claude).getByRole('button', { name: "Save Claude Code's settings" }));
    await waitFor(() => expect(set).toHaveBeenCalledWith('r9', 'claude-code', { permissions: 'auto', primary_model: null, secondary_model: 'haiku', network: null }));
  });

  it('holds a bad model name back, and shows a refused save in its words', async () => {
    const set = vi
      .spyOn(api, 'setCoderSettings')
      .mockRejectedValue(new RequestFailed(422, { kind: 'agathos_daimon_coder_settings_invalid', meaning: 'Only her witness sets her coder’s settings.', request_id: 'x' }));
    const { claude } = await open(coders);
    fireEvent.change(within(claude).getByLabelText('Model for the primary'), { target: { value: '__other' } });
    const typed = within(claude).getByLabelText("Model for the primary: the model's name");
    fireEvent.change(typed, { target: { value: 'not a model' } });
    expect((within(claude).getByRole('button', { name: "Save Claude Code's settings" }) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(typed, { target: { value: 'claude-opus-4-1' } });
    fireEvent.click(within(claude).getByRole('button', { name: "Save Claude Code's settings" }));
    await waitFor(() => expect(set).toHaveBeenCalled());
    expect(await within(claude).findByText('Only her witness sets her coder’s settings.')).toBeTruthy();
  });

  it('is the witness’s alone: a refused read shows no settings, no caps and no start instructions', async () => {
    vi.spyOn(api, 'adapters').mockResolvedValue([]);
    vi.spyOn(api, 'coders').mockRejectedValue(new RequestFailed(404, null));
    const work = vi.spyOn(api, 'work').mockResolvedValue({ caps } as unknown as WorkLine);
    card('wren', 'r9');
    await screen.findByRole('region', { name: 'Her coder' });
    await new Promise((r) => setTimeout(r, 10));
    expect(screen.queryByRole('group', { name: "Claude Code's settings" })).toBeNull();
    expect(screen.queryByRole('group', { name: "Her coder's caps" })).toBeNull();
    expect(screen.queryByText(/as her primary$/)).toBeNull();
    expect(work).not.toHaveBeenCalled();
  });

  it('says the last read, each reported fallback with both times, and a change not read yet', async () => {
    const at = (h: number, m: number) => new Date(2026, 11, 14, h, m).toISOString();
    const hm = (iso: string) => new Date(iso).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
    const read: CoderSettings = {
      ...defaults[0],
      set_at: at(14, 10),
      last_read: { by: 'launcher', at: at(14, 2) },
      changed_since_read: true,
      fallbacks: [
        { id: 'f2', at: at(13, 40), command: 'launcher', used: 'cache', reason: 'unreachable', mode: 'auto', reported_at: at(14, 2) },
        { id: 'f1', at: at(12, 5), command: 'delegate', used: 'defaults', reason: 'refused', mode: null, reported_at: at(12, 30) },
        { id: 'f0', at: 'not-a-clock', command: 'launcher', used: 'defaults', reason: 'malformed', mode: 'ask', reported_at: at(12, 31) },
      ],
    };
    vi.useFakeTimers({ toFake: ['Date'], now: new Date(2026, 11, 14, 15, 0) });
    try {
      const { claude } = await open({ ...coders, settings: [read, defaults[1]] });
      expect(within(claude).getByText(`Last read by the launcher at ${hm(at(14, 2))}.`)).toBeTruthy();
      expect(within(claude).getByText('Changed since the last read; applies at the next start.')).toBeTruthy();
      const lines = within(within(claude).getByRole('list', { name: "Claude Code's fallbacks" })).getAllByRole('listitem').map((li) => li.textContent);
      expect(lines).toEqual([
        `The launcher started on its cached settings (Auto) at ${hm(at(13, 40))} because Oneiroi couldn't be reached; reported at ${hm(at(14, 2))}.`,
        `The delegate started on the defaults at ${hm(at(12, 5))} because Oneiroi refused the read; reported at ${hm(at(12, 30))}.`,
        `The launcher started on the defaults (Ask me) at not-a-clock because Oneiroi's answer couldn't be read; reported at ${hm(at(12, 31))}.`,
      ]);
      expect(within(claude).getByText("A start that couldn't reach Oneiroi says so in its terminal; it shows here after the next start that can.")).toBeTruthy();
      // With nothing changed and no fallbacks, neither line shows; the terminal line always does.
      const codex = screen.getByRole('group', { name: "Codex's settings" });
      expect(within(codex).queryByText(/Changed since the last read/)).toBeNull();
      expect(within(codex).queryByRole('list')).toBeNull();
      expect(within(codex).getByText(/says so in its terminal/)).toBeTruthy();
    } finally {
      vi.useRealTimers();
    }
  });

  it('gives each runtime its start as her primary: Remote Control for Claude Code, the terminal and no tmux for Codex', async () => {
    const { claude, codex } = await open(coders);
    expect(within(claude).getByText('Starting Claude Code as her primary')).toBeTruthy();
    expect(within(claude).getByText('oneiroi-claude-code wren')).toBeTruthy();
    expect(within(claude).getByText(/open it from the Claude app's session list/)).toBeTruthy();
    expect(within(claude).getByText(/delegation, the Codex wake/)).toBeTruthy();
    expect(within(claude).getByText(/Its next start runs on: permissions Auto; the primary's model its own default/)).toBeTruthy();
    expect(within(codex).getByText('oneiroi-codex wren')).toBeTruthy();
    expect(within(codex).getByText(/runs in the terminal it was started in, with no tmux to attach to/)).toBeTruthy();
    expect(within(codex).getByText(/her letters and the bell/)).toBeTruthy();
    expect(within(codex).getByText(/network in the sandbox on/)).toBeTruthy();
    expect(within(codex).queryByText(/Remote Control on/)).toBeNull();
  });

  it('shows the caps on the steps her coder holds read only, with a link to Work where they are set', async () => {
    await open(coders, { caps } as unknown as WorkLine);
    const box = await screen.findByRole('group', { name: "Her coder's caps" });
    expect(within(box).getByText('Her Claude Code at once (code and docs steps): code: 2 of 4 (120.8, 123.8); docs: 0 of 3.')).toBeTruthy();
    expect(within(box).getByRole('link', { name: 'Work' }).getAttribute('href')).toMatch(/^#\/work/);
    expect(within(box).queryByRole('button')).toBeNull();
    expect(within(box).queryByRole('spinbutton')).toBeNull();
  });

  it("keeps an unsaved draft through a start's read, and takes a save's values", async () => {
    vi.spyOn(api, 'adapters').mockResolvedValue([]);
    vi.spyOn(api, 'coders').mockResolvedValue(coders);
    vi.spyOn(api, 'work').mockRejectedValue(new RequestFailed(404, null));
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false, staleTime: Infinity } } });
    render(
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={{ id: 'r9', slug: 'wren', name: 'Wren' }}>
          <OnYourComputer />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    const codex = await screen.findByRole('group', { name: "Codex's settings" });
    const networkOff = () => (within(codex).getByLabelText('Network in the Codex sandbox') as HTMLSelectElement).value === 'off';
    fireEvent.change(within(codex).getByLabelText('Network in the Codex sandbox'), { target: { value: 'off' } });
    expect(networkOff()).toBe(true);

    // A start's read: only the last read changes. The draft stays.
    const read: CoderSettings = { ...defaults[1], last_read: { by: 'launcher', at: new Date().toISOString() } };
    act(() => queries.setQueryData(settingsKey('r9', 'coders'), { ...coders, settings: [defaults[0], read] }));
    expect(await screen.findByText(/Last read by the launcher/)).toBeTruthy();
    expect(networkOff()).toBe(true);

    // Another tab's save: the draft takes what was saved.
    const saved: CoderSettings = { ...read, set_at: new Date().toISOString(), network: true };
    act(() => queries.setQueryData(settingsKey('r9', 'coders'), { ...coders, settings: [defaults[0], saved] }));
    await waitFor(() => expect(networkOff()).toBe(false));
    expect((within(screen.getByRole('group', { name: "Codex's settings" })).getByLabelText('Network in the Codex sandbox') as HTMLSelectElement).value).toBe('on');
  });

  it("puts each runtime's settings through its own route", async () => {
    const fetched = vi.spyOn(globalThis, 'fetch').mockImplementation(() => Promise.resolve(new Response(JSON.stringify(coders), { status: 200 })));
    await api.setCoderSettings('r9', 'codex', { permissions: 'auto', primary_model: null, secondary_model: 'o3', network: true });
    expect(fetched.mock.calls.map(([path, init]) => [path, init?.method, init?.body ?? null])).toEqual([
      ['/v1/residents/r9/coders/settings/codex', 'PUT', JSON.stringify({ permissions: 'auto', primary_model: null, secondary_model: 'o3', network: true })],
    ]);
  });
});
