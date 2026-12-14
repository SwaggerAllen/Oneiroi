import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { RequestFailed } from '../../api/client';
import { PermissionEntry, type CoderPermissionAbout, type TrussEntry } from './PermissionEntry';

const prompt = (about: Partial<CoderPermissionAbout> = {}): TrussEntry<CoderPermissionAbout> => ({
  kind: 'coder_permission',
  ref: 'p1',
  since: '2026-12-13T10:00:00Z',
  screen: 'bell',
  about: {
    request_id: 'p1',
    step: '123.8',
    role: 'primary',
    runtime: 'codex',
    tool: 'Bash',
    summary: 'mix test <b>bold</b>',
    delegation_id: null,
    expires_at: new Date(Date.now() + 4 * 60_000).toISOString(),
    ...about,
  },
});

describe('a permission prompt from her coder', () => {
  // Vitest runs without globals, so testing-library's own cleanup never arms (conventions §9).
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it('names the runtime, the tool and the step, shows the summary as text, and the time left', () => {
    const { container } = render(<PermissionEntry entry={prompt()} onAnswer={() => Promise.resolve('sent')} />);
    expect(screen.getByText('Codex wants to run Bash · 123.8')).toBeTruthy();
    expect(screen.getByText('mix test <b>bold</b>')).toBeTruthy();
    expect(container.querySelector('b')).toBeNull();
    expect(screen.getByText(/m \d+s left$/)).toBeTruthy();
  });

  it('marks a secondary, and names a runtime it does not know as given', () => {
    render(<PermissionEntry entry={prompt({ role: 'secondary', runtime: 'claude-code', delegation_id: 'd1' })} onAnswer={() => Promise.resolve('sent')} />);
    expect(screen.getByText('Claude Code wants to run Bash · 123.8 · secondary')).toBeTruthy();
    cleanup();
    render(<PermissionEntry entry={prompt({ runtime: 'aider', step: null })} onAnswer={() => Promise.resolve('sent')} />);
    expect(screen.getByText('aider wants to run Bash')).toBeTruthy();
  });

  it('allows: both buttons wait while it is sent, then stay off with what it came to', async () => {
    let settle: (o: 'sent') => void = () => undefined;
    const onAnswer = vi.fn(() => new Promise<'sent'>((r) => (settle = r)));
    render(<PermissionEntry entry={prompt()} onAnswer={onAnswer} />);
    fireEvent.click(screen.getByRole('button', { name: 'Allow' }));
    expect(onAnswer).toHaveBeenCalledWith('allow');
    expect((screen.getByRole('button', { name: 'Allow' }) as HTMLButtonElement).disabled).toBe(true);
    expect((screen.getByRole('button', { name: 'Deny' }) as HTMLButtonElement).disabled).toBe(true);
    settle('sent');
    expect(await screen.findByText('Sent: allowed.')).toBeTruthy();
    expect((screen.getByRole('button', { name: 'Deny' }) as HTMLButtonElement).disabled).toBe(true);
  });

  it.each([
    ['sent', 'deny', 'Sent: denied.'],
    ['expired', 'deny', 'This prompt timed out and was denied.'],
    ['superseded', 'allow', 'Answered at the machine; this tap did nothing.'],
    ['answered_at_machine', 'allow', 'Answered at the machine; this tap did nothing.'],
  ] as const)('says what a %s answer came to', async (outcome, decision, words) => {
    render(<PermissionEntry entry={prompt()} onAnswer={() => Promise.resolve(outcome)} />);
    fireEvent.click(screen.getByRole('button', { name: decision === 'allow' ? 'Allow' : 'Deny' }));
    expect(await screen.findByText(words)).toBeTruthy();
  });

  it('says a refusal and lets it be answered again', async () => {
    const onAnswer = vi.fn(() => Promise.reject(new RequestFailed(403, { kind: 'truss_refused', meaning: 'Only her witness answers her coder.', request_id: 'x' })));
    render(<PermissionEntry entry={prompt()} onAnswer={onAnswer} />);
    fireEvent.click(screen.getByRole('button', { name: 'Deny' }));
    expect(await screen.findByText('Only her witness answers her coder.')).toBeTruthy();
    await waitFor(() => expect((screen.getByRole('button', { name: 'Deny' }) as HTMLButtonElement).disabled).toBe(false));
  });

  it('shows an outcome the bell already holds, with no buttons to tap', () => {
    render(<PermissionEntry entry={prompt()} onAnswer={() => Promise.resolve('sent')} outcome={{ outcome: 'sent', decision: 'deny' }} />);
    expect(screen.getByText('Sent: denied.')).toBeTruthy();
    expect((screen.getByRole('button', { name: 'Allow' }) as HTMLButtonElement).disabled).toBe(true);
  });
});
