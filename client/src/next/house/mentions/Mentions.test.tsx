import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { api, type HouseContract } from '../../../api/client';
import type { QueueOverview, TaskSessions } from '../../../api/types';
import { houseKeys } from '../../live/notices';
import { Composer } from '../Composer';
import type { Where } from './list';

// The mention list on the thread composer (client#62, client#65, client#68,
// client#69), by screen:next-house's examples: Andrew writing; Lily,
// Scarlett and Mira; task 194 open, Lily's coder its worker.

const member = (kind: 'witness' | 'resident', id: string, name: string, handles: string[]) => ({ kind, id, name, handles, joined_at: '2026-12-01T00:00:00Z', signed_version: 1 });
const contract = {
  household_id: 'h1',
  in_force: null,
  versions: [],
  ballots: [],
  members: [member('witness', 'a1', 'Andrew', ['Andrew', 'andrew']), member('resident', 'lily', 'Lily', ['lily', 'Lily']), member('resident', 'scarlett', 'Scarlett', ['scarlett', 'Scarlett']), member('resident', 'mira', 'Mira', ['mira', 'Mira'])],
} as HouseContract;
const task = (number: number, title: string, status = 'open') => ({ number, title, status, archived_at: null, opened_at: '2026-12-15T00:00:00Z' });
const overview = { household_id: 'h1', me: 'witness:a1', members: [], tasks: [task(194, 'Mentions'), task(191, 'Closed', 'complete')] } as unknown as QueueOverview;
const sessions194 = {
  residents: [
    { resident_id: 'lily', name: 'Lily', readable: true, writable: true, locked_reason: null, session_key: null, state: 'none' },
    { resident_id: 'scarlett', name: 'Scarlett', readable: true, writable: true, locked_reason: null, session_key: null, state: 'none' },
  ],
  worker: { resident_id: 'lily', name: "Lily's coder", state: 'working', started_at: null },
} as TaskSessions;

const TICK = String.fromCharCode(96);

function mount(where?: Where, send = vi.fn().mockResolvedValue(undefined), focus = true) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  render(
    <QueryClientProvider client={client}>
      <Composer label="Reply in the thread" wordsLabel="Your reply" sendLabel="Reply" placeholder="Reply" send={send} draft="test|mentions" mentions={where} />
    </QueryClientProvider>,
  );
  const box = screen.getByLabelText('Your reply') as HTMLTextAreaElement;
  if (focus) act(() => box.focus());
  return { box, send, client };
}

/** A keystroke's result: the value as typing leaves it, the caret at its end. */
const type = (box: HTMLTextAreaElement, value: string, inputType = 'insertText') => fireEvent.input(box, { target: { value }, inputType });
const options = () => screen.queryAllByRole('option').filter((o) => !o.closest('[hidden]'));
const texts = () => options().map((o) => o.querySelector('span')?.textContent);
const settle = () => new Promise((r) => setTimeout(r, 30));

beforeEach(() => {
  vi.spyOn(api, 'me').mockResolvedValue({ account_id: 'a1', email: 'a@example.com', residents: [] });
  vi.spyOn(api, 'householdContract').mockResolvedValue(contract);
  vi.spyOn(api, 'queue').mockResolvedValue(overview);
  vi.spyOn(api, 'householdTaskSessions').mockImplementation(async (n: number) => {
    if (n === 194) return sessions194;
    throw new Error('no such task');
  });
});
afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

describe('in a house thread', () => {
  it('(1) @sc offers @scarlett; Tab puts it in with one space, the caret after it', async () => {
    const { box } = mount({ kind: 'house' });
    await waitFor(() => expect(api.householdContract).toHaveBeenCalled());
    type(box, 'Thanks @sc');
    await waitFor(() => expect(texts()).toEqual(['@scarlett']));
    fireEvent.keyDown(box, { key: 'Tab' });
    expect(box.value).toBe('Thanks @scarlett ');
    await waitFor(() => expect(box.selectionStart).toBe('Thanks @scarlett '.length));
    expect(options()).toEqual([]);
  });

  it('(2) @ alone opens nothing', async () => {
    const { box } = mount({ kind: 'house' });
    type(box, '@');
    await settle();
    expect(options()).toEqual([]);
  });

  it('(3) an address opens nothing, nor does pasted text', async () => {
    const { box } = mount({ kind: 'house' });
    await waitFor(() => expect(api.householdContract).toHaveBeenCalled());
    type(box, 'allen@sc');
    await settle();
    expect(options()).toEqual([]);
    type(box, "see @scarlett's note @sc", 'insertFromPaste');
    await settle();
    expect(options()).toEqual([]);
  });

  it('text the citation picker or anything else puts in opens nothing', async () => {
    const { box } = mount({ kind: 'house' });
    await waitFor(() => expect(api.householdContract).toHaveBeenCalled());
    fireEvent.change(box, { target: { value: '@sc' } });
    await settle();
    expect(options()).toEqual([]);
  });

  it('a word character before @ blocks the list even outside the BMP', async () => {
    const { box } = mount({ kind: 'house' });
    type(box, '😀@l');
    await waitFor(() => expect(texts()).toEqual(['@lily']));
    for (const prefix of ['𐐀', '²', '\u0301', '‿']) {
      type(box, prefix + '@l');
      expect(options()).toEqual([]);
    }
  });

  it('(32) composition filters matches, keeps its keys and allows a tap', async () => {
    vi.mocked(api.householdContract).mockResolvedValue({ ...contract, members: [...contract.members, member('resident', 'lou', 'Lou', ['lou'])] });
    const { box } = mount({ kind: 'house' });
    type(box, 'hi @!');
    box.setSelectionRange(4, 4);
    fireEvent.compositionStart(box);
    const compose = (data: string) => {
      const end = 4 + data.length;
      fireEvent.input(box, { inputType: 'insertCompositionText', isComposing: true, data, target: { value: 'hi @' + data + '!', selectionStart: end, selectionEnd: end } });
    };
    compose('l');
    await waitFor(() => expect(texts()).toEqual(['@lily', '@lou']));
    for (const key of ['ArrowDown', 'ArrowUp', 'Enter', 'Tab', 'Escape']) {
      expect(fireEvent.keyDown(box, { key, isComposing: true })).toBe(true);
      expect(fireEvent.keyDown(box, { key })).toBe(true);
      expect(options()[0].getAttribute('aria-selected')).toBe('true');
    }
    compose('li');
    expect(texts()).toEqual(['@lily']);
    fireEvent.pointerDown(options()[0], { pointerType: 'touch' });
    fireEvent.click(options()[0]);
    fireEvent.compositionEnd(box, { data: 'li' });
    expect(box.value).toBe('hi @lily !');
    expect([box.selectionStart, box.selectionEnd]).toEqual([9, 9]);
    expect(document.activeElement).toBe(box);
    expect(options()).toEqual([]);
  });

  it('starting and committing composition keep matching rows open', async () => {
    const { box } = mount({ kind: 'house' });
    type(box, '@l');
    await waitFor(() => expect(texts()).toEqual(['@lily']));
    fireEvent.compositionStart(box);
    expect(texts()).toEqual(['@lily']);
    fireEvent.compositionEnd(box, { data: 'li' });
    type(box, '@li', 'insertFromComposition');
    expect(texts()).toEqual(['@lily']);
    fireEvent.keyDown(box, { key: 'Tab' });
    expect(box.value).toBe('@lily ');
  });

  it("Safari's committing Enter stays with the input method after compositionend", async () => {
    const { box } = mount({ kind: 'house' });
    fireEvent.compositionStart(box);
    fireEvent.input(box, { inputType: 'insertCompositionText', isComposing: true, target: { value: '@l' } });
    await waitFor(() => expect(texts()).toEqual(['@lily']));
    fireEvent.compositionEnd(box, { data: '@l' });
    expect(fireEvent.keyDown(box, { key: 'Enter', isComposing: false, keyCode: 229 })).toBe(true);
    expect(box.value).toBe('@l');
    expect(texts()).toEqual(['@lily']);
    fireEvent.keyDown(box, { key: 'Enter' });
    expect(box.value).toBe('@lily ');
  });

  it('a tap without compositionend leaves the next mention usable', async () => {
    const { box } = mount({ kind: 'house' });
    fireEvent.compositionStart(box);
    fireEvent.input(box, { inputType: 'insertCompositionText', isComposing: true, target: { value: '@l' } });
    fireEvent.click(await screen.findByRole('option'));
    expect(box.value).toBe('@lily ');
    type(box, '@lily @sc');
    fireEvent.keyDown(box, { key: 'Enter' });
    expect(box.value).toBe('@lily @scarlett ');
  });

  it('scrolls the seventh active row into view before Enter', async () => {
    const members = Array.from({ length: 8 }, (_, i) => member('resident', String(i), 'L' + i, ['l' + i]));
    vi.mocked(api.householdContract).mockResolvedValue({ ...contract, members });
    const { box } = mount({ kind: 'house' });
    type(box, '@l');
    await waitFor(() => expect(options()).toHaveLength(8));
    const seventh = options()[6];
    seventh.scrollIntoView = vi.fn();
    for (let i = 0; i < 6; i++) fireEvent.keyDown(box, { key: 'ArrowDown' });
    expect(seventh.scrollIntoView).toHaveBeenCalledWith({ block: 'nearest' });
    expect(box.getAttribute('aria-activedescendant')).toBe(seventh.id);
    fireEvent.keyDown(box, { key: 'Enter' });
    expect(box.value).toBe('@l6 ');
  });

  it('(4) Esc closes it for that @, and it stays closed as typing goes on', async () => {
    const { box } = mount({ kind: 'house' });
    type(box, '@sc');
    await waitFor(() => expect(texts()).toEqual(['@scarlett']));
    fireEvent.keyDown(box, { key: 'Escape' });
    expect(options()).toEqual([]);
    type(box, '@sca');
    await settle();
    expect(options()).toEqual([]);
    expect(box.value).toBe('@sca');
  });

  it('(5) Enter completes while a row is active, with no new line; with none it is left alone', async () => {
    const { box } = mount({ kind: 'house' });
    type(box, '@sc');
    await waitFor(() => expect(texts()).toEqual(['@scarlett']));
    const enter = new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true });
    box.dispatchEvent(enter);
    expect(enter.defaultPrevented).toBe(true);
    await waitFor(() => expect(box.value).toBe('@scarlett '));
    const plain = new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true });
    box.dispatchEvent(plain);
    expect(plain.defaultPrevented).toBe(false);
  });

  it("(6) a name typed whole and then 's closes the list", async () => {
    const { box } = mount({ kind: 'house' });
    type(box, '@scarlett');
    await waitFor(() => expect(texts()).toEqual(['@scarlett']));
    type(box, "@scarlett's");
    await waitFor(() => expect(options()).toEqual([]));
  });

  it('(7) backspacing into a completed mention opens the list again', async () => {
    const { box } = mount({ kind: 'house' });
    type(box, '@sc');
    await waitFor(() => expect(texts()).toEqual(['@scarlett']));
    fireEvent.keyDown(box, { key: 'Tab' });
    await waitFor(() => expect(box.value).toBe('@scarlett '));
    type(box, '@scarl', 'deleteContentBackward');
    await waitFor(() => expect(texts()).toEqual(['@scarlett']));
  });

  it('(8) inside a code span nothing opens', async () => {
    const { box } = mount({ kind: 'house' });
    await waitFor(() => expect(api.householdContract).toHaveBeenCalled());
    type(box, TICK + '@sc');
    await settle();
    expect(options()).toEqual([]);
  });

  it('(9) @T: the line, which Tab and Enter leave alone', async () => {
    const { box } = mount({ kind: 'house' });
    type(box, '@T');
    expect(await screen.findByText("Type a task's number")).toBeTruthy();
    const tab = new KeyboardEvent('keydown', { key: 'Tab', bubbles: true, cancelable: true });
    box.dispatchEvent(tab);
    expect(tab.defaultPrevented).toBe(false);
    expect(box.value).toBe('@T');
  });

  it('(11, 12) @t194-s: her session row alone, put in with a capital T; Up and Down move the row', async () => {
    const { box } = mount({ kind: 'house' });
    type(box, '@T194');
    await waitFor(() => expect(texts()).toEqual(['@T194', '@T194-lily', '@T194-scarlett', '@T194-lily-coder']));
    fireEvent.keyDown(box, { key: 'ArrowDown' });
    fireEvent.keyDown(box, { key: 'ArrowDown' });
    expect(box.getAttribute('aria-activedescendant')).toBe(options()[2].id);
    type(box, '@t194-s');
    await waitFor(() => expect(texts()).toEqual(['@T194-scarlett']));
    fireEvent.keyDown(box, { key: 'Tab' });
    expect(box.value).toBe('@T194-scarlett ');
  });

  it('(13) a closed task offers nothing', async () => {
    const { box } = mount({ kind: 'house' });
    await waitFor(() => expect(api.queue).toHaveBeenCalled());
    type(box, '@T191');
    await settle();
    expect(options()).toEqual([]);
  });

  it('a tap completes, keeping the focus in the box', async () => {
    const { box } = mount({ kind: 'house' });
    type(box, 'hi @l');
    await waitFor(() => expect(texts()).toEqual(['@lily']));
    const down = new MouseEvent('mousedown', { bubbles: true, cancelable: true });
    options()[0].dispatchEvent(down);
    expect(down.defaultPrevented).toBe(true);
    fireEvent.click(options()[0]);
    expect(box.value).toBe('hi @lily ');
  });
});

describe("in task 194's thread", () => {
  it('reads members, open tasks and sessions on first focus and stale refocus', async () => {
    const { box } = mount({ kind: 'task', task: 194 }, undefined, false);
    const reads = [api.householdContract, api.queue, api.householdTaskSessions];
    for (const read of reads) expect(read).not.toHaveBeenCalled();
    act(() => box.focus());
    type(box, '@l');
    await waitFor(() => expect(texts()).toEqual(['@lily']));
    act(() => box.blur());
    act(() => box.focus());
    for (const read of reads) expect(read).toHaveBeenCalledTimes(1);
    act(() => box.blur());
    vi.spyOn(Date, 'now').mockReturnValue(Date.now() + 61_000);
    act(() => box.focus());
    for (const read of reads) expect(read).toHaveBeenCalledTimes(2);
  });

  it('household and thread notices refresh all mention reads, queue notices only open tasks', async () => {
    const { box, client } = mount({ kind: 'task', task: 194 });
    type(box, '@l');
    await waitFor(() => expect(texts()).toEqual(['@lily']));
    act(() => box.blur());
    for (const stream of ['household-h1', 'threads-h1', 'queue-h1', 'household-reacts-h1']) {
      vi.clearAllMocks();
      const keys = houseKeys({ stream, position: 1, kind: 'X', ref: null });
      await act(async () => {
        await Promise.all(keys.map((queryKey) => client.invalidateQueries({ queryKey })));
      });
      const all = stream === 'household-h1' || stream === 'threads-h1';
      expect(api.householdContract).toHaveBeenCalledTimes(all ? 1 : 0);
      expect(api.householdTaskSessions).toHaveBeenCalledTimes(all ? 1 : 0);
      expect(api.queue).toHaveBeenCalledTimes(all || stream === 'queue-h1' ? 1 : 0);
    }
  });

  it('(14) @l: her session only, no round, and what it does is part of the row', async () => {
    const { box } = mount({ kind: 'task', task: 194 });
    type(box, '@l');
    await waitFor(() => expect(texts()).toEqual(['@lily']));
    expect(options()[0].textContent).toContain('only her session on #194, no round');
  });

  it('(16) @m: Mira is not on the task, so nothing', async () => {
    const { box } = mount({ kind: 'task', task: 194 });
    await waitFor(() => expect(api.householdTaskSessions).toHaveBeenCalledWith(194));
    type(box, '@m');
    await settle();
    expect(options()).toEqual([]);
  });
});

describe('everywhere', () => {
  it('(23) completed or typed by hand, the same words are sent', async () => {
    const { box, send } = mount({ kind: 'house' });
    type(box, '@sc');
    await waitFor(() => expect(texts()).toEqual(['@scarlett']));
    fireEvent.keyDown(box, { key: 'Tab' });
    type(box, '@scarlett hello');
    fireEvent.click(screen.getByRole('button', { name: 'Reply' }));
    await waitFor(() => expect(send).toHaveBeenCalledWith('@scarlett hello', 'all'));
  });

  it('(24) the members not loaded: the line, Enter left alone, nothing to choose', async () => {
    vi.spyOn(api, 'householdContract').mockRejectedValue(new Error('down'));
    const { box } = mount({ kind: 'house' });
    type(box, '@sc');
    expect(await screen.findByText('Members not loaded: what you type is sent as written')).toBeTruthy();
    const enter = new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true });
    box.dispatchEvent(enter);
    expect(enter.defaultPrevented).toBe(false);
  });

  it('(29) a composer given no place offers nothing and is no combobox', async () => {
    const { box } = mount(undefined);
    type(box, '@l');
    await settle();
    expect(box.getAttribute('role')).toBeNull();
    expect(options()).toEqual([]);
    expect(api.householdContract).not.toHaveBeenCalled();
  });

  it('(32) the box is the combobox, its active row announced while focus stays in it', async () => {
    const { box } = mount({ kind: 'house' });
    type(box, '@l');
    await waitFor(() => expect(texts()).toEqual(['@lily']));
    expect(box.getAttribute('role')).toBe('combobox');
    expect(box.getAttribute('aria-expanded')).toBe('true');
    expect(box.getAttribute('aria-activedescendant')).toBe(options()[0].id);
    expect(document.getElementById(box.getAttribute('aria-controls')!)?.getAttribute('role')).toBe('listbox');
    expect(options()[0].getAttribute('aria-selected')).toBe('true');
    expect(document.activeElement).toBe(box);
    fireEvent.blur(box);
    await waitFor(() => expect(options()).toEqual([]));
  });

  it("(13) the server's note on a mention that woke nobody is said under the box", async () => {
    const { box } = mount({ kind: 'house' }, vi.fn().mockResolvedValue('Task #191 is closed, so @T191 woke nobody.'));
    fireEvent.change(box, { target: { value: '@T191 still?' } });
    fireEvent.click(screen.getByRole('button', { name: 'Reply' }));
    expect(await screen.findByText('Task #191 is closed, so @T191 woke nobody.')).toBeTruthy();
  });
});
