import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { fireEvent, render, screen } from '@testing-library/react';
import type { ReactNode } from 'react';
import { describe, expect, it } from 'vitest';
import type { Message } from '../../api/types';
import { MessageView } from './Chat';

// kumbukumbu#146: her reply that is also in a thread shows in her chat
// already read, one line (its thread and first words), opening in full.
const reply = (thread: Message['thread']): Message =>
  ({
    role: 'assistant',
    content: 'I read the draft. The second section still says the old rule; I will fix it.',
    turn_ref: 't-1',
    sent_at: '2026-12-08T10:00:00Z',
    session_key: 'k',
    instant_inferred: false,
    thread,
  }) as unknown as Message;

// Her words read citations with her kinds (client#38), a query.
const wrapper = ({ children }: { children: ReactNode }) => <QueryClientProvider client={new QueryClient()}>{children}</QueryClientProvider>;

describe('a thread reply in her chat', () => {
  it('shows one line naming its thread, the whole reply on a tap', () => {
    const { container } = render(<MessageView m={reply({ thread: 'threads/work-task-9', reply: 3 })} unreadRule={false} domainRule={null} onCite={() => {}} reacts={null} />, { wrapper });
    const summary = screen.getByText(/In work-task-9: I read the draft/);
    const details = container.querySelector('details') as HTMLDetailsElement;
    expect(details.getAttribute('data-thread')).toBe('threads/work-task-9');
    expect(details.open).toBe(false);
    fireEvent.click(summary);
    expect(details.open).toBe(true);
  });

  it('shows a reply in no thread as before', () => {
    const { container } = render(<MessageView m={reply(null)} unreadRule={false} domainRule={null} onCite={() => {}} reacts={null} />, { wrapper });
    expect(container.querySelector('details')).toBeNull();
    expect(container.textContent).toContain('I read the draft');
  });
});
