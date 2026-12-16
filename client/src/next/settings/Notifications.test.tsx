import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { api, type PushDevice } from '../../api/client';
import { SubjectContext } from '../state/resident';
import { turnOff } from '../shell/push';
import { Notifications } from './Notifications';

// This browser's own subscription, as its service worker would hold it.
const local = vi.hoisted(() => ({ endpoint: null as string | null }));

vi.mock('../shell/push', () => ({
  currentEndpoint: () => Promise.resolve(local.endpoint),
  pushState: () => Promise.resolve(local.endpoint ? 'on' : 'ready'),
  turnOn: vi.fn(),
  turnOff: vi.fn(),
}));

const OLD = 'https://oneiroi.onrender.com';
const NEW = 'https://oneiroi.ai';

// This browser on the old origin; a second browser on the same origin;
// this same browser's own subscription made on the new origin.
const mineOld: PushDevice = { endpoint: 'https://web.push.apple.com/this-browser-old', origin: OLD, subscribed_at: '2026-11-20T10:00:00Z' };
const otherBrowserOld: PushDevice = { endpoint: 'https://fcm.googleapis.com/fcm/send/other-browser', origin: OLD, subscribed_at: '2026-11-21T10:00:00Z' };
const mineNew: PushDevice = { endpoint: 'https://web.push.apple.com/this-browser-new', origin: NEW, subscribed_at: '2026-12-08T10:00:00Z' };

function config(subscriptions: PushDevice[]) {
  return { enabled: true, public_key: 'pk', devices: subscriptions.length, subscriptions, answered: 'subscribed' as const, answered_at: '2026-11-20T10:00:00Z' };
}

function page() {
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={{ id: 'r1', slug: 'wren', name: 'Wren' }}>
        <Notifications />
      </SubjectContext.Provider>
    </QueryClientProvider>,
  );
}

async function rows() {
  const list = await screen.findByRole('list', { name: 'Your subscriptions' });
  return within(list).getAllByRole('listitem');
}

describe('Settings › Notifications (gaia#81)', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    local.endpoint = null;
  });
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it('labels each subscription by its origin, and says when the origin was not recorded', async () => {
    vi.spyOn(api, 'pushConfig').mockResolvedValue(config([mineOld, mineNew, { ...otherBrowserOld, origin: null }]));
    page();
    const [a, b, c] = await rows();
    expect(a.textContent).toContain(OLD);
    expect(b.textContent).toContain(NEW);
    expect(c.textContent).toContain('Origin not recorded');
    expect(a.textContent).toContain(new Date(mineOld.subscribed_at).toLocaleString());
  });

  it('turns any row off on the server, whether or not it is this device, and sends no label', async () => {
    local.endpoint = mineOld.endpoint;
    vi.spyOn(api, 'pushConfig').mockResolvedValue(config([mineOld, otherBrowserOld]));
    const unsubscribe = vi.spyOn(api, 'unsubscribePush').mockResolvedValue(undefined);
    page();
    const [, other] = await rows();
    fireEvent.click(within(other).getByRole('button', { name: 'Turn off' }));
    await waitFor(() => expect(unsubscribe).toHaveBeenCalledWith(otherBrowserOld.endpoint));
    expect(unsubscribe).toHaveBeenCalledTimes(1);
  });

  it('the local control ends the browser subscription and stops delivery to its endpoint', async () => {
    local.endpoint = mineOld.endpoint;
    vi.mocked(turnOff).mockResolvedValue(mineOld.endpoint);
    vi.spyOn(api, 'pushConfig').mockResolvedValue(config([mineOld, mineNew]));
    const unsubscribe = vi.spyOn(api, 'unsubscribePush').mockResolvedValue(undefined);
    page();
    await rows();
    await screen.findByText('This browser is subscribed.');
    const localButton = screen.getAllByRole('button', { name: 'Turn off' }).find((button) => !button.closest('li'));
    fireEvent.click(localButton!);
    await screen.findByText('This browser is unsubscribed.');
    expect(turnOff).toHaveBeenCalledTimes(1);
    expect(unsubscribe).toHaveBeenCalledWith(mineOld.endpoint);
    expect(unsubscribe).toHaveBeenCalledTimes(1);
  });

  it('leaves the local browser subscription intact when its server row is turned off', async () => {
    local.endpoint = mineOld.endpoint;
    vi.spyOn(api, 'pushConfig').mockResolvedValueOnce(config([mineOld, mineNew])).mockResolvedValue(config([mineNew]));
    const unsubscribe = vi.spyOn(api, 'unsubscribePush').mockResolvedValue(undefined);
    page();
    const [first] = await rows();
    fireEvent.click(within(first).getByRole('button', { name: 'Turn off' }));
    await screen.findByText(/browser subscription is unchanged/);
    await screen.findByText(/still subscribed/);
    expect(unsubscribe).toHaveBeenCalledWith(mineOld.endpoint);
    expect(turnOff).not.toHaveBeenCalled();
    expect(await rows()).toHaveLength(1);
    expect(screen.getByRole('button', { name: 'Turn on notifications' })).toBeTruthy();
  });
});
