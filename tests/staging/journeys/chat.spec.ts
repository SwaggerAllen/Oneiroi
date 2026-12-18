import type { WebSocketRoute } from '@playwright/test';
import { test, expect } from '../browser.js';
import { fixtures } from '../manifest.js';
import { app, signIn } from './account.js';

const question = 'Where did we leave off?';
const partial = 'We had just reached';

// brain#111, brain#114, brain#61. Only status streams. Stop captures the
// words so far. Script the session at the browser boundary, never start a turn.
test('J08 reconnect during chat, stop and reload a single captured reply', async ({ page, baseURL }) => {
  let channel!: WebSocketRoute;
  let topic: string;
  let session: { key: string };
  let joins = 0;
  let ref = '';
  let submissions = 0;
  let stops = 0;
  const emit = (event: string, fields = {}) =>
    channel.send(JSON.stringify([null, null, topic, event, { turn_ref: ref, ...fields }]));

  const socketOrigin = baseURL!.replace('https:', 'wss:');
  await page.routeWebSocket(socketOrigin + '/socket/websocket**', (socket) => {
    const server = socket.connectToServer();
    server.onMessage((data) => {
      const frame = JSON.parse(data.toString());
      const [, , name, event, payload] = frame;
      if (name.startsWith('session:') && event === 'phx_reply' && payload.status === 'ok') {
        if (joins) expect(name).toBe(topic);
        channel = socket;
        topic = name;
        joins++;
        if (ref && !stops) payload.response.running = ref;
      }
      socket.send(JSON.stringify(frame));
    });
  });

  await page.route(baseURL + '/v1/residents/**', async (route) => {
    const request = route.request();
    const { pathname, searchParams } = new URL(request.url());
    if (request.method() === 'GET') {
      if (!stops || !searchParams.has('limit') || !pathname.includes('/sessions/'))
        return route.fallback();
      expect(pathname.endsWith('/sessions/' + session.key)).toBe(true);
      const messages = [question, partial].map((content, i) => ({
        content,
        role: i ? 'assistant' : 'user',
        actor: { kind: i ? 'resident' : 'witness', id: null, model: null },
        turn_ref: ref,
        session_key: session.key,
        cursor: '1:' + i,
        sent_at: '2026-01-01T00:00:00Z',
        domain: null,
        domain_tagged: false,
        instant_inferred: false,
        refusal: false,
      }));
      return route.fulfill({ json: { session, messages, more: false } });
    }
    expect(request.method()).toBe('POST');
    if (pathname.endsWith('/sessions') && request.postDataJSON().kind === 'main')
      return route.fallback();
    const [, resident, key] = topic.split(':');
    const sessionPath = '/v1/residents/' + resident + '/sessions/' + key;
    if (pathname === sessionPath + '/turns') {
      submissions++;
      const body = request.postDataJSON();
      expect(body.text).toBe(question);
      expect(body.client_ref).toMatch(/^[A-Za-z0-9_-]{8,64}$/);
      ref = body.client_ref;
      return route.fulfill({ status: 202, json: { turn_ref: ref, state: 'running' } });
    }
    expect(pathname).toBe(sessionPath + '/stop');
    stops++;
    await route.fulfill({ status: 204 });
    emit('turn');
  });

  const firstPage = page.waitForResponse(/\/sessions\/[^/?]+\?limit=/);
  await page.goto(app + '#/chat');
  await signIn(page, fixtures.aged);
  const transcript = await (await firstPage).json();
  expect(transcript.messages).toHaveLength(0);
  session = transcript.session;
  await expect.poll(() => joins).toBe(1);
  const send = page.getByRole('button', { name: 'Send', exact: true });
  const live = page.locator('[data-live=true]');
  const answer = page.getByText(partial, { exact: true });
  await page.getByRole('textbox', { name: /^Message / }).fill(question);
  await send.click();
  await expect.poll(() => submissions).toBe(1);
  emit('turn_started');
  await expect(live).toContainText('THINKING');
  emit('status', { state: 'tool', detail: { name: 'journal_read' } });
  await expect(live).toContainText('TOOL · journal_read');
  await expect(answer).toHaveCount(0);

  await channel.close({ code: 1012 });
  await expect.poll(() => joins, { timeout: 15000 }).toBe(2);
  emit('status', { state: 'thinking', detail: null });
  await expect(live).toContainText('THINKING');
  // A fresh document has no live state. Only the join can restore the step.
  await page.reload();
  await expect(live).toContainText('THINKING');
  await expect(page.getByText(question, { exact: true })).toHaveCount(1);
  await expect(answer).toHaveCount(0);
  await page.getByRole('button', { name: /^Stop .* turn$/ }).click();

  const captured = async () => {
    await expect(answer).toBeVisible();
    await expect(page.getByText(question, { exact: true })).toHaveCount(1);
    await expect(page.locator('[data-turn="' + ref + '"]')).toHaveCount(2);
    await expect(live).toHaveCount(0);
    await expect(send).toBeVisible();
    expect([submissions, stops]).toEqual([1, 1]);
  };
  await captured();
  await page.reload();
  await captured();
});
