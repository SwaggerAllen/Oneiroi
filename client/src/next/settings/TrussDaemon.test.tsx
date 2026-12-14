import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { RequestFailed } from '../../api/client';
import { SubjectContext } from '../state/resident';
import { TrussDaemon, trussDaemonApi, type TrussRegistration } from './TrussDaemon';

const online: TrussRegistration = { token_hash: 'h1', machine: 'studio', daemon_id: 'd1', online: true, since: '2026-12-13T09:00:00Z', version: '0.1.0' };
const offline: TrussRegistration = { token_hash: 'h2', machine: 'laptop', daemon_id: 'd2', online: false, since: '2026-12-12T22:00:00Z', version: null };

function card(canEdit = true) {
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>
        <TrussDaemon canEdit={canEdit} />
      </SubjectContext.Provider>
    </QueryClientProvider>,
  );
}

describe('the truss daemon (screen:next-settings, Her coder)', () => {
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it('lists each registration: machine, online or offline since when, version', async () => {
    vi.spyOn(trussDaemonApi, 'list').mockResolvedValue([online, offline]);
    card();
    expect(await screen.findByText(/^studio · online since .+ · version 0\.1\.0$/)).toBeTruthy();
    expect(screen.getByText(/^laptop · offline since /)).toBeTruthy();
  });

  it('registers a machine and shows its token once, with where it goes', async () => {
    const list = vi.spyOn(trussDaemonApi, 'list').mockResolvedValue([]);
    const register = vi.spyOn(trussDaemonApi, 'register').mockResolvedValue({ token: 'tk_secret', registration: { ...online, machine: 'studio' } });
    card();
    fireEvent.change(await screen.findByLabelText('Machine'), { target: { value: ' studio ' } });
    fireEvent.click(screen.getByRole('button', { name: 'Register' }));
    await waitFor(() => expect(register).toHaveBeenCalledWith('studio'));
    expect((await screen.findByLabelText('Truss daemon token')).textContent).toBe('tk_secret');
    expect(screen.getByText('Put this in ~/.config/oneiroi/truss/token on studio (setup.sh coder does it for you).')).toBeTruthy();
    await waitFor(() => expect(list).toHaveBeenCalledTimes(2));
    fireEvent.click(screen.getByRole('button', { name: 'Done' }));
    expect(screen.queryByLabelText('Truss daemon token')).toBeNull();
  });

  it('revokes on the second tap alone, saying every coder keeps its token', async () => {
    vi.spyOn(trussDaemonApi, 'list').mockResolvedValue([online]);
    const revoke = vi.spyOn(trussDaemonApi, 'revoke').mockResolvedValue(undefined);
    card();
    fireEvent.click(await screen.findByRole('button', { name: 'Revoke' }));
    expect(revoke).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole('button', { name: 'Revoke — tap again' }));
    await waitFor(() => expect(revoke).toHaveBeenCalledWith('h1'));
    expect(await screen.findByText("Revoked the daemon on studio; every coder's own token keeps working.")).toBeTruthy();
  });

  it('reads only for her: no register, no revoke', async () => {
    vi.spyOn(trussDaemonApi, 'list').mockResolvedValue([online]);
    card(false);
    expect(await screen.findByText(/^studio · online since/)).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Revoke' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Register' })).toBeNull();
  });

  it('shows nothing when the read is refused', async () => {
    const list = vi.spyOn(trussDaemonApi, 'list').mockRejectedValue(new RequestFailed(403, { kind: 'forbidden', meaning: 'no', request_id: 'x' }));
    const { container } = card();
    await waitFor(() => expect(list).toHaveBeenCalled());
    expect(container.textContent).toBe('');
  });
});
