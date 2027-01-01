import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import type { ReactNode } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import { SubjectContext } from '../state/resident';
import { Letters, Seeds } from './Character';
import { intentions, seeds } from './storyData';
import { FileEdit } from './FileEdit';
import { NoteAction } from './NoteAction';

function wrap(children: ReactNode) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return (
    <QueryClientProvider client={client}>
      <SubjectContext.Provider value={{ id: 'r1', slug: 'mira', name: 'Mira' }}>{children}</SubjectContext.Provider>
    </QueryClientProvider>
  );
}

describe('Soul pages', () => {
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it('a consent-shaped action goes only with a note', async () => {
    const run = vi.fn(() => Promise.resolve());
    render(wrap(<NoteAction label="Affirm" confirm="Affirm with this note" placeholder="why" run={run} area={['soul']} />));
    fireEvent.click(screen.getByRole('button', { name: 'Affirm' }));
    const go = screen.getByRole('button', { name: 'Affirm with this note' }) as HTMLButtonElement;
    expect(go.disabled).toBe(true);
    fireEvent.change(screen.getByRole('textbox'), { target: { value: '  kept it all week ' } });
    expect(go.disabled).toBe(false);
    fireEvent.click(go);
    await waitFor(() => expect(run).toHaveBeenCalledWith('kept it all week'));
  });

  it('reads her letters only after saying a receipt is left', async () => {
    const read = vi.spyOn(api, 'selfLetters').mockResolvedValue({
      letters: [{ number: 1, text: 'Dear next me', model: null, written_at: '2026-11-01T00:00:00Z', delivered_at: null, delivered_to: null }],
      receipts: [],
    });
    render(wrap(<Letters onBack={() => undefined} />));
    expect(screen.getByText(/leaves a receipt Mira sees/)).toBeTruthy();
    expect(read).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole('button', { name: /Read them/ }));
    expect(await screen.findByText('Dear next me')).toBeTruthy();
    expect(read).toHaveBeenCalledTimes(1);
  });

  it('shows a seed’s origin as a turn reference, linked only where he can open it', async () => {
    vi.spyOn(api, 'seeds').mockResolvedValue(seeds);
    vi.spyOn(api, 'intentions').mockResolvedValue([]);
    render(wrap(<Seeds onBack={() => undefined} />));
    const open = await screen.findByRole('link', { name: /turn t-7/ });
    expect(open.getAttribute('href')).toBe('#/r/mira/chat/turn/s-12/t-7');
    expect(screen.getByText(/Planted in turn t-2, in a session you can't open/)).toBeTruthy();
    expect(screen.queryByRole('link', { name: /turn t-2/ })).toBeNull();
    expect(screen.getAllByRole('link')).toHaveLength(1);
    expect(screen.getByText('No change intentions yet.')).toBeTruthy();
  });

  it('shows her change intentions read only: beside the seed they aim at, the rest listed', async () => {
    vi.spyOn(api, 'seeds').mockResolvedValue(seeds);
    vi.spyOn(api, 'intentions').mockResolvedValue(intentions);
    render(wrap(<Seeds onBack={() => undefined} />));
    const beside = await screen.findByText('Let this one go; it was never mine.');
    expect(beside.parentElement?.textContent).toContain('To read slower.');
    expect(screen.getByText(/CHANGE INTENTIONS AIMED ELSEWHERE · 3/)).toBeTruthy();
    expect(screen.getByText(/INTENTION 2 · ACTED · AT HABIT 1/)).toBeTruthy();
    expect(screen.getByText('Acted with habit 3')).toBeTruthy();
    expect(screen.getByText(/INTENTION 3 · DROPPED · AT SOUL LINE 2/)).toBeTruthy();
    expect(screen.getByText('“I still mean it as it stands.”')).toBeTruthy();
    expect(screen.getByText(/INTENTION 4 · OPEN · AT POSITION 2/)).toBeTruthy();
    expect(screen.getAllByRole('button', { name: /^Copy citation/ })).toHaveLength(3);
    expect(screen.getAllByRole('button', { name: /^(?!Copy citation)/ }).map((b) => b.textContent)).toEqual(['‹ Soul']);
  });

  it('keeps the seeds when her intentions cannot be read', async () => {
    vi.spyOn(api, 'seeds').mockResolvedValue(seeds);
    vi.spyOn(api, 'intentions').mockRejectedValue(new Error('no'));
    render(wrap(<Seeds onBack={() => undefined} />));
    expect(await screen.findByText(/Her change intentions couldn't be read: no/)).toBeTruthy();
    expect(screen.getByText('To read slower.')).toBeTruthy();
  });

  it('proposes an identity-file edit with a note, and says it waits on her', async () => {
    vi.spyOn(api, 'files').mockResolvedValue([{ name: 'SOUL.md', content: 'I am.' }]);
    const propose = vi.spyOn(api, 'proposeFile').mockResolvedValue({ ref: 'se-1' });
    render(wrap(<FileEdit file="SOUL.md" onDone={() => undefined} />));
    const text = (await screen.findByDisplayValue('I am.')) as HTMLTextAreaElement;
    const send = screen.getByRole('button', { name: 'Propose to Mira' }) as HTMLButtonElement;
    fireEvent.change(text, { target: { value: 'I am, still.' } });
    expect(send.disabled).toBe(true);
    fireEvent.change(screen.getByRole('textbox', { name: 'Note' }), { target: { value: 'a comma' } });
    fireEvent.click(send);
    expect(await screen.findByText(/Proposed to Mira/)).toBeTruthy();
    expect(propose).toHaveBeenCalledWith('r1', 'SOUL.md', 'I am, still.', 'a comma');
  });

  it('gives the file as proposed its own "+" (client#47), not shown while the file is still being read', async () => {
    let read!: (f: { name: string; content: string }[]) => void;
    vi.spyOn(api, 'files').mockReturnValue(new Promise((r) => (read = r)) as never);
    render(wrap(<FileEdit file="SOUL.md" onDone={() => undefined} />));
    // The "+" WithCite draws beside this text area itself, not another's.
    const plusBeside = (box: HTMLElement) => Array.from(box.parentElement!.parentElement!.children).find((c) => c.matches('button[aria-label="Add a citation"]')) ?? null;
    const text = screen.getByRole('textbox', { name: 'SOUL.md, as you propose it' }) as HTMLTextAreaElement;
    expect(text.disabled).toBe(true);
    expect(plusBeside(text)).toBeNull();
    expect(plusBeside(screen.getByRole('textbox', { name: 'Note' }))).not.toBeNull();
    await act(async () => read([{ name: 'SOUL.md', content: 'I am.' }]));
    expect(await screen.findByDisplayValue('I am.')).toBe(text);
    expect(text.disabled).toBe(false);
    expect(plusBeside(text)).not.toBeNull();
  });
});
