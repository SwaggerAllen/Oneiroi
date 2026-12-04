import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { Composer } from './Composer';
import { sendHint } from './sendTo';

const recipients = [
  { id: 'r1', name: 'Lily', role: 'resident' as const },
  { id: 'r2', name: 'Scarlett', role: 'judge' as const },
];

function mount(props: Partial<Parameters<typeof Composer>[0]> = {}) {
  const send = vi.fn().mockResolvedValue(undefined);
  render(
    <QueryClientProvider client={new QueryClient()}>
      <Composer label="Send" wordsLabel="Your message" sendLabel="Send it" placeholder={(to) => (to ? `To ${to.name}, in the pool` : 'Say something in the pool')} send={send} draft="test|thread" {...props} />
    </QueryClientProvider>,
  );
  return send;
}

afterEach(cleanup);

describe('the shared composer (client#18)', () => {
  it('without recipients is the house box alone: no Send to', async () => {
    const send = mount({ placeholder: 'Reply in “The herons”' });
    expect(screen.queryByLabelText('Send to')).toBeNull();
    expect(screen.queryByRole('checkbox')).toBeNull();
    fireEvent.change(screen.getByLabelText('Your message'), { target: { value: 'Hello' } });
    fireEvent.click(screen.getByRole('button', { name: 'Send it' }));
    await waitFor(() => expect(send).toHaveBeenCalledWith('Hello', 'all'));
    await waitFor(() => expect((screen.getByLabelText('Your message') as HTMLTextAreaElement).value).toBe(''));
  });

  it('with recipients sends to All by default, starting a round', async () => {
    const send = mount({ recipients });
    const to = screen.getByLabelText('Send to') as HTMLSelectElement;
    expect(to.value).toBe('all');
    expect([...to.options].map((o) => o.text)).toEqual(['All', 'Lily', 'Scarlett (judge)']);
    expect(screen.getByText('Starts a round')).toBeTruthy();
    expect(screen.getByPlaceholderText('Say something in the pool')).toBeTruthy();
    fireEvent.change(screen.getByLabelText('Your message'), { target: { value: 'Which models?' } });
    fireEvent.click(screen.getByRole('button', { name: 'Send it' }));
    await waitFor(() => expect(send).toHaveBeenCalledWith('Which models?', 'all'));
  });

  it('sends to one resident by id, the hint and the placeholder naming her', async () => {
    const send = mount({ recipients });
    fireEvent.change(screen.getByLabelText('Send to'), { target: { value: 'r1' } });
    expect(screen.getByText('Wakes only Lily')).toBeTruthy();
    expect(screen.getByPlaceholderText('To Lily, in the pool')).toBeTruthy();
    fireEvent.change(screen.getByLabelText('Your message'), { target: { value: 'Your pick?' } });
    fireEvent.click(screen.getByRole('button', { name: 'Send it' }));
    await waitFor(() => expect(send).toHaveBeenCalledWith('Your pick?', 'r1'));
  });

  it('says a refusal and keeps the words', async () => {
    mount({ send: vi.fn().mockRejectedValue(new Error('thread_closed: The pool is closed.')) });
    fireEvent.change(screen.getByLabelText('Your message'), { target: { value: 'Late' } });
    fireEvent.click(screen.getByRole('button', { name: 'Send it' }));
    expect(await screen.findByRole('status')).toBeTruthy();
    expect((screen.getByLabelText('Your message') as HTMLTextAreaElement).value).toBe('Late');
  });

  it('sends nothing empty', () => {
    mount({ recipients });
    expect((screen.getByRole('button', { name: 'Send it' }) as HTMLButtonElement).disabled).toBe(true);
  });

  it('hints what sending does', () => {
    expect(sendHint(null)).toBe('Starts a round');
    expect(sendHint(recipients[1])).toBe('Wakes only Scarlett');
  });
});
