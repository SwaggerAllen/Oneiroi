import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { Message } from '../../api/types';
import { installApi } from '../../stories/mockApi';
import { SubjectContext } from '../state/resident';
import { startAt } from '../state/testing';
import { MessageView } from './Chat';
import { ChatTab } from './ChatTab';
import { chatApi, session } from './storyData';
import { ToolCallList, ToolCallPanel } from './ToolCall';
import { PANELS_STYLE, callNumbers } from './toolCalls';
import { LONG_TEXT, REFUSAL, foldedRead, longWrite, privateCall, privateList, refusedRead, sealedCall, sealedList, turnCalls } from './toolCallData';

// kumbukumbu#258, brain#227 (screen:next-chat, "Opening a call"): a tool
// call opens whole, as the server gives it, and a closed turn says only why.

window.matchMedia ??= (media: string) =>
  ({ matches: true, media, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList;

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

function Frame({ children }: { children: ReactNode }) {
  return (
    <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
      <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>{children}</SubjectContext.Provider>
    </QueryClientProvider>
  );
}

const panel = () => render(<ToolCallPanel residentId="r1" turnRef="t-2" number={1} />, { wrapper: Frame });

describe('a tool call opened whole', () => {
  it('example 1: a refused read shows both argument panels, identical, both keys marked nowhere in the schema, the schema and the whole refusal', async () => {
    const read = vi.spyOn(api, 'toolCall').mockResolvedValue(refusedRead);
    const { container } = panel();
    expect(await screen.findByText('Identical, character for character.')).toBeTruthy();
    expect(read).toHaveBeenCalledWith('r1', 't-2', 1);
    const emitted = screen.getByLabelText('arguments as emitted');
    const received = screen.getByLabelText('arguments as received');
    expect(emitted.textContent).toBe(refusedRead.emitted?.text);
    expect(received.textContent).toBe(emitted.textContent);
    expect(screen.getByText(refusedRead.emitted?.label ?? '')).toBeTruthy();
    expect(screen.getByText(refusedRead.received?.label ?? '')).toBeTruthy();
    const keys = within(screen.getByText("Keys the schema doesn't have").parentElement as HTMLElement).getAllByRole('listitem');
    expect(keys.map((k) => k.textContent)).toEqual(["file: found nowhere in this tool's schema", "depth: found nowhere in this tool's schema"]);
    expect(screen.getByText('Schema offered on this turn')).toBeTruthy();
    expect(screen.getByLabelText("the tool's schema").textContent).toBe(JSON.stringify(refusedRead.schema?.tool, null, 2));
    expect(screen.getByText('digest sha256:4f1c9a')).toBeTruthy();
    expect(screen.getByText('Whole tool list')).toBeTruthy();
    expect(screen.getByLabelText('the result').textContent).toBe(REFUSAL);
    // Nothing shown back when it does not differ; no "not matched".
    expect(screen.queryByText('She was shown back')).toBeNull();
    expect(container.textContent).not.toContain('not matched');
  });

  it("keys that could not be checked say so, never an empty list that reads as a clean call", async () => {
    vi.spyOn(api, 'toolCall').mockResolvedValue(longWrite);
    panel();
    const block = (await screen.findByText("Keys the schema doesn't have")).parentElement as HTMLElement;
    expect(block.dataset.keys).toBe('unchecked');
    expect(within(block).getByText(/^Could not be checked: /)).toBeTruthy();
    expect(within(block).queryAllByRole('listitem')).toHaveLength(0);
  });

  it('a folded family says its keys were not offered, beside the keys found nowhere', async () => {
    vi.spyOn(api, 'toolCall').mockResolvedValue(foldedRead);
    panel();
    const block = (await screen.findByText("Keys the schema doesn't have")).parentElement as HTMLElement;
    expect(block.dataset.keys).toBe('folded');
    expect(within(block).getByText(/family was folded on this turn/)).toBeTruthy();
    expect(within(block).getAllByRole('listitem')).toHaveLength(2);
  });

  it('example 5: a 60,000-character document write shows and copies whole, on desktop and phone', async () => {
    expect(LONG_TEXT).toHaveLength(60000);
    vi.spyOn(api, 'toolCall').mockResolvedValue(longWrite);
    const writeText = vi.fn(() => Promise.resolve());
    Object.defineProperty(navigator, 'clipboard', { value: { writeText }, configurable: true });
    panel();
    const emitted = await screen.findByLabelText('arguments as emitted');
    expect(emitted.textContent).toBe(LONG_TEXT);
    expect(screen.getByLabelText('arguments as received').textContent).toBe(LONG_TEXT);
    // Untruncated and wrapping anywhere: a pre, no clipping class of the tool line.
    expect(emitted.tagName).toBe('PRE');
    fireEvent.click(screen.getByRole('button', { name: 'Copy arguments as emitted' }));
    expect(writeText).toHaveBeenCalledWith(LONG_TEXT);
    expect((writeText.mock.calls[0] as unknown as [string])[0]).toHaveLength(60000);
    expect(await screen.findByText('Copied.')).toBeTruthy();
    // Desktop side by side, a phone stacked: as many columns of at least
    // 280px as fit (jsdom has no layout, so the mechanism is what is held).
    const panels = emitted.closest('[data-panels="argument"]') as HTMLElement;
    expect(panels.style.display).toBe('grid');
    expect(panels.style.gridTemplateColumns).toBe(PANELS_STYLE.gridTemplateColumns);
    expect(String(PANELS_STYLE.gridTemplateColumns)).toMatch(/auto-fit.*minmax\(min\(280px, 100%\), 1fr\)/);
    expect(panels.children).toHaveLength(2);
    Object.defineProperty(navigator, 'clipboard', { value: undefined, configurable: true });
  });

  it('example 12: a sealed turn says it is sealed and shows no call or count', async () => {
    vi.spyOn(api, 'toolCall').mockResolvedValue(sealedCall);
    const { container } = panel();
    const said = await screen.findByText('This turn is sealed.');
    expect(said.getAttribute('role')).toBe('status');
    expect(container.textContent).toBe('This turn is sealed.');

    cleanup();
    vi.spyOn(api, 'toolCalls').mockResolvedValue(sealedList);
    const list = render(<TurnCallsHarness />, { wrapper: Frame });
    expect(await screen.findByText('This turn is sealed.')).toBeTruthy();
    expect(list.container.querySelectorAll('li')).toHaveLength(0);
    expect(list.container.textContent).not.toMatch(/\d/);
  });

  it('example 13: a private session says it is private, not sealed', async () => {
    vi.spyOn(api, 'toolCall').mockResolvedValue(privateCall);
    const { container } = panel();
    expect(await screen.findByText("This conversation is private: she hasn't shared it.")).toBeTruthy();
    expect(container.textContent).not.toMatch(/sealed/);

    cleanup();
    vi.spyOn(api, 'toolCalls').mockResolvedValue(privateList);
    const list = render(<TurnCallsHarness />, { wrapper: Frame });
    expect(await screen.findByText("This conversation is private: she hasn't shared it.")).toBeTruthy();
    expect(list.container.textContent).not.toMatch(/sealed/);
  });
});

function TurnCallsHarness() {
  return <ToolCallList residentId="r1" turnRef="t-2" />;
}

const msg = (role: string, turn_ref: string, content: string): Message =>
  ({ role, turn_ref, content, sent_at: '2026-12-20T09:14:00Z', session_key: 'k', instant_inferred: false, cursor: `${turn_ref}-${content}` }) as unknown as Message;

describe('opening a call from the chat', () => {
  it('a tool line opens its call by its number among its turn\'s tool lines', async () => {
    const messages = [
      msg('user', 't-1', 'Read the journal.'),
      msg('tool', 't-1', 'records_read journal'),
      msg('assistant', 't-1', 'Done.'),
      msg('user', 't-2', 'And the plan.'),
      msg('tool', 't-2', 'records_read plan'),
      msg('tool', 't-2', 'records_write plan'),
    ];
    const numbers = callNumbers(messages);
    expect([...numbers.entries()]).toEqual([
      [1, 1],
      [4, 1],
      [5, 2],
    ]);
    const read = vi.spyOn(api, 'toolCall').mockResolvedValue(longWrite);
    render(<MessageView m={messages[5]} unreadRule={false} domainRule={null} onCite={() => {}} reacts={null} residentId="r1" callNumber={numbers.get(5)} />, { wrapper: Frame });
    const line = screen.getByRole('button', { name: /records_write plan/ });
    expect(line.textContent).toBe('↳ records_write plan');
    fireEvent.click(line);
    await screen.findByText(/Call 2 of 3/);
    expect(read).toHaveBeenCalledWith('r1', 't-2', 2);
  });

  it("the failed turn's row lists its calls, and each opens", async () => {
    startAt('#/r/lily/chat');
    installApi(
      chatApi({
        captureFailures: [{ turn_ref: 't-9', session_key: session.key, reason: 'brain_turn_crashed', failed_at: '2026-12-20T09:20:00Z' }],
        toolCalls: { ...turnCalls, turn_ref: 't-9' },
        toolCall: refusedRead,
      }),
    );
    const calls = vi.spyOn(api, 'toolCalls');
    const one = vi.spyOn(api, 'toolCall');
    render(<ChatTab residentId="r1" residentName="Lily" path="" />, { wrapper: Frame });
    const row = (await screen.findByText(/Lily couldn't answer/)).parentElement as HTMLElement;
    fireEvent.click(within(row).getByRole('button', { name: 'Tool calls' }));
    const first = await within(row).findByRole('button', { name: '1 · records_read · read · refused' });
    expect(within(row).getByRole('button', { name: '2 · records_write · write' })).toBeTruthy();
    expect(calls).toHaveBeenCalledWith('r1', 't-9');
    fireEvent.click(first);
    await waitFor(() => expect(one).toHaveBeenCalledWith('r1', 't-9', 1));
    expect(await screen.findByText('Identical, character for character.')).toBeTruthy();
  });
});

// brain/tools#20 (task #246, examples 6 to 8): the host beside the model,
// and the stream's count said as 0 or as not recorded, never left blank.
describe("a call's host and its stream's count", () => {
  it('example 8: the host a stream named is shown beside the model; one that named none says not recorded', async () => {
    vi.spyOn(api, 'toolCall').mockResolvedValue({ ...refusedRead, head: { ...refusedRead.head!, host: 'SomeHost' } });
    const { unmount } = panel();
    expect((await screen.findByText(/Call 1 of 3/)).textContent).toContain('anthropic/claude-opus-5.5 · host SomeHost · platform');
    unmount();
    vi.spyOn(api, 'toolCall').mockResolvedValue(refusedRead);
    panel();
    expect((await screen.findByText(/Call 1 of 3/)).textContent).toContain('anthropic/claude-opus-5.5 · host not recorded · platform');
  });

  it('a count of zero says 0, a count never kept says not recorded, and a runner has no stream count', async () => {
    vi.spyOn(api, 'toolCall').mockResolvedValue({ ...refusedRead, emitted: { ...refusedRead.emitted!, undecodable: 0 } });
    const { unmount } = panel();
    expect(await screen.findByText('0 stream events could not be decoded')).toBeTruthy();
    unmount();
    vi.spyOn(api, 'toolCall').mockResolvedValue({ ...refusedRead, emitted: { ...refusedRead.emitted!, undecodable: 1 } });
    const second = panel();
    expect(await screen.findByText('1 stream event could not be decoded')).toBeTruthy();
    second.unmount();
    vi.spyOn(api, 'toolCall').mockResolvedValue(refusedRead);
    const third = panel();
    expect(await screen.findByText('Stream events that could not be decoded: not recorded')).toBeTruthy();
    third.unmount();
    vi.spyOn(api, 'toolCall').mockResolvedValue({ ...refusedRead, head: { ...refusedRead.head!, runtime: 'runner' }, emitted: { ...refusedRead.emitted!, pieces: null } });
    panel();
    await screen.findByText(/Call 1 of 3/);
    expect(screen.queryByText(/could not be decoded/)).toBeNull();
  });
});
