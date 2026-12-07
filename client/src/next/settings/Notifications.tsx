import { useQuery, useQueryClient } from '@tanstack/react-query';
import { api } from '../../api/client';
import { currentEndpoint, pushState, turnOff, turnOn, type PushState } from '../shell/push';
import { useNotificationsAsk } from '../shell/notifications';
import { useSubject } from '../state/resident';
import { useShell } from '../state/store';
import { Card, Said } from './common';
import { answerLine, isThisDevice, originLabel, plural } from './logic';
import * as css from './settings.css';
import { useAct } from './useAct';
import { meKey } from '../state/keys';

/** What this device can do, in words, for every state but on and ready. */
const DEVICE: Partial<Record<PushState, string>> = {
  unsupported: "This browser can't receive notifications.",
  install:
    'On an iPhone, notifications work from the Home Screen app. In Safari, tap Share, then Add to Home Screen, and open Oneiroi from there; this page will offer to turn them on.',
  denied: "Notifications are blocked for Oneiroi in this device's settings.",
};

/**
 * Notifications on this device (gaia#15): on or off here, a test to
 * every device, the account's devices one by one with the origin each
 * was turned on from and its own "Turn off" (gaia#68), and the account's
 * answer (gaia#25). "This device" is the row whose endpoint is exactly
 * this browser's own subscription's, drawn here alone. What they are
 * for is the explainer the bell opens.
 */
export function Notifications() {
  const { name } = useSubject();
  const queries = useQueryClient();
  const setOverlay = useShell((s) => s.setOverlay);
  const device = useQuery({
    queryKey: meKey('push-state'),
    queryFn: pushState,
    staleTime: 60_000,
  });
  const config = useQuery({
    queryKey: meKey('push-config'),
    queryFn: api.pushConfig,
    staleTime: 60_000,
  });
  // This browser's own endpoint, never sent anywhere: only compared.
  const mine = useQuery({
    queryKey: meKey('push-endpoint'),
    queryFn: currentEndpoint,
    staleTime: 60_000,
  });
  const ask = useNotificationsAsk();
  const act = useAct();
  const reread = () => {
    void queries.invalidateQueries({ queryKey: meKey('push-state') });
    void queries.invalidateQueries({ queryKey: meKey('push-config') });
    void queries.invalidateQueries({ queryKey: meKey('push-endpoint') });
    void queries.invalidateQueries({
      queryKey: ['resident'],
      predicate: (q) => q.queryKey.includes('bell'),
    });
  };
  const run = (work: () => Promise<string>) => void act.run(work).finally(reread);
  // The test goes to every device of yours, so it says what each did,
  // under the labels the list gives them.
  const test = useAct();
  const label = (endpoint: string, origin: string | null) => `${originLabel(origin)}${isThisDevice(endpoint, mine.data) ? ' (this device)' : ''}`;
  const sendTest = () =>
    void test.run(async () => {
      const { sent } = await api.testPush();
      return sent.length === 0 ? 'No device of yours is subscribed.' : sent.map((s) => `${label(s.endpoint, s.origin)}: ${s.result}`).join('; ');
    });
  // A row's "Turn off" stops pushes to that subscription on the server,
  // from any origin, whether or not it is this device (gaia#68).
  const off = useAct();
  const turnOffRow = (endpoint: string) =>
    void off
      .run(async () => {
        await api.unsubscribePush(endpoint);
        return 'Turned off.';
      })
      .finally(reread);
  const state = device.data;
  const enabled = config.data?.enabled ?? false;

  return (
    <>
      <Card title="This device" witness>
        <p className={css.note}>
          You'll be told when {name} writes without being written to (a check-in, a letter, a round) and when something first waits on you. The notification says only that there's
          something new, never what.{' '}
          <button type="button" className={css.quiet} onClick={() => setOverlay('push')}>
            What they're for ›
          </button>
        </p>
        {device.isPending && <p className={css.note}>Checking this device…</p>}
        {state && DEVICE[state] && <p className={css.text}>{DEVICE[state]}</p>}
        {state === 'ready' && !enabled && config.data && <p className={css.text}>Notifications aren't set up on the server yet.</p>}
        {state === 'ready' && enabled && (
          <>
            <p className={css.text}>Off for this device.</p>
            <div>
              <button
                type="button"
                className={css.primary}
                disabled={act.busy}
                onClick={() =>
                  run(async () => {
                    const key = config.data?.public_key;
                    if (!key) throw new Error("Notifications aren't set up on the server yet.");
                    await api.subscribePush(await turnOn(key, name));
                    return 'Notifications are on for this device.';
                  })
                }
              >
                Turn on notifications
              </button>
            </div>
          </>
        )}
        {state === 'on' && (
          <>
            <p className={css.text}>On for this device.</p>
            <div className={css.row}>
              <button
                type="button"
                className={css.quiet}
                disabled={act.busy}
                onClick={() =>
                  run(async () => {
                    const endpoint = await turnOff();
                    if (endpoint) await api.unsubscribePush(endpoint);
                    return 'Notifications are off for this device.';
                  })
                }
              >
                Turn off
              </button>
            </div>
          </>
        )}
        <Said said={act.said} />
      </Card>

      <Card title="Your account">
        {config.data ? (
          <>
            <p className={css.text}>{config.data.devices === 0 ? 'No device of yours is on.' : `${plural(config.data.devices, 'device')} on.`}</p>
            {config.data.subscriptions.length > 0 && (
              <ul className={css.list} aria-label="Your devices">
                {config.data.subscriptions.map((d) => (
                  <li key={d.endpoint} className={css.line}>
                    <span>
                      Turned on at {originLabel(d.origin)} on {new Date(d.subscribed_at).toLocaleDateString()}
                      {isThisDevice(d.endpoint, mine.data) && <strong> · This device</strong>}
                    </span>
                    <button type="button" className={css.quiet} disabled={off.busy} onClick={() => turnOffRow(d.endpoint)}>
                      Turn off
                    </button>
                  </li>
                ))}
              </ul>
            )}
            <Said said={off.said} />
            <p className={css.note}>{answerLine(config.data.answered, config.data.answered_at)}</p>
            {(config.data.devices > 0 || state === 'on') && (
              <div>
                <button type="button" className={css.secondary} disabled={test.busy} onClick={sendTest}>
                  Send a test
                </button>
              </div>
            )}
            <Said said={test.said} />
            {ask.ask && (
              <div>
                <button type="button" className={css.quiet} onClick={ask.decline}>
                  No thanks, on every device
                </button>
              </div>
            )}
          </>
        ) : (
          <p className={css.note}>Reading…</p>
        )}
      </Card>
    </>
  );
}
