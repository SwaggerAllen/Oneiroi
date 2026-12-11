import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { api, type PushDevice } from '../../api/client';
import { SubjectContext } from '../state/resident';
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
  const list = await screen.findByRole('list', { name: 'Your devices' });
  return within(list).getAllByRole('listitem');
}

const marked = (row: HTMLElement) => within(row).queryByText(/This device/) !== null;

describe('Settings › Notifications (gaia#68)', () => {
  beforeEach(() => {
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
    expect(within(a).getByText(/Turned on at oneiroi\.onrender\.com/)).toBeTruthy();
    expect(within(b).getByText(/Turned on at oneiroi\.ai/)).toBeTruthy();
    expect(within(c).getByText(/Turned on at origin not recorded/)).toBeTruthy();
  });

  it('marks the row whose endpoint is exactly this browser’s subscription', async () => {
    local.endpoint = mineOld.endpoint;
    vi.spyOn(api, 'pushConfig').mockResolvedValue(config([mineOld]));
    page();
    const [row] = await rows();
    await waitFor(() => expect(marked(row)).toBe(true));
  });

  it('marks no row when this browser holds no subscription', async () => {
    vi.spyOn(api, 'pushConfig').mockResolvedValue(config([mineOld, otherBrowserOld, mineNew]));
    page();
    const all = await rows();
    // Let the endpoint read settle before trusting the absence.
    await screen.findByText('Off for this device.');
    expect(all.map(marked)).toEqual([false, false, false]);
  });

  it('never marks a second browser on the same origin', async () => {
    local.endpoint = mineOld.endpoint;
    vi.spyOn(api, 'pushConfig').mockResolvedValue(config([mineOld, otherBrowserOld]));
    page();
    const [mine, other] = await rows();
    await waitFor(() => expect(marked(mine)).toBe(true));
    expect(marked(other)).toBe(false);
  });

  it('never marks this same browser’s subscription made on the other origin', async () => {
    local.endpoint = mineOld.endpoint;
    vi.spyOn(api, 'pushConfig').mockResolvedValue(config([mineOld, mineNew]));
    page();
    const [here, there] = await rows();
    await waitFor(() => expect(marked(here)).toBe(true));
    expect(marked(there)).toBe(false);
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

  it('says how the test went under the same labels', async () => {
    local.endpoint = mineOld.endpoint;
    vi.spyOn(api, 'pushConfig').mockResolvedValue(config([mineOld, mineNew]));
    vi.spyOn(api, 'testPush').mockResolvedValue({
      sent: [
        { device: 'web.push.apple.com', endpoint: mineOld.endpoint, origin: OLD, result: 'delivered' },
        { device: 'web.push.apple.com', endpoint: mineNew.endpoint, origin: NEW, result: 'delivered' },
      ],
    });
    page();
    const [here] = await rows();
    await waitFor(() => expect(marked(here)).toBe(true));
    fireEvent.click(screen.getByRole('button', { name: 'Send a test' }));
    expect(await screen.findByText('oneiroi.onrender.com (this device): delivered; oneiroi.ai: delivered')).toBeTruthy();
  });
});
