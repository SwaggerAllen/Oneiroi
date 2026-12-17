import type { Page } from '@playwright/test';
import { test, expect } from '../browser.js';
import { fixtures } from '../manifest.js';

type Target = typeof fixtures.small;
const app = '/client/index.html';
const queue = '/v1/household/queue';
const taskPath = (task: Target) => `${queue}/tasks/${task.number}`;
const taskHash = (task: Target) => `#/work/task/${task.number}`;
const escapePattern = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

async function signIn(page: Page, target: Target) {
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  const form = page.locator('form').filter({ has: page.getByLabel('Password', { exact: true }) });
  await form.getByLabel('Email').fill(target.email);
  await form.getByLabel('Password').fill(target.password);
  await form.getByRole('button', { name: 'Sign in' }).click();
  await expect(page.getByRole('button', { name: /choose a subject$/ })).toBeVisible();
}

async function signOut(page: Page) {
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  await page.getByRole('button', { name: 'Sign out' }).click();
  await expect(page.getByRole('button', { name: 'Sign in' })).toBeVisible();
}

async function verifyTask(page: Page, target: Target) {
  await expect(page).toHaveURL(app + taskHash(target));
  await expect(page.getByRole('heading', { name: target.title, exact: true })).toBeVisible();
  await expect(page.getByText(new RegExp(`^#${target.number} · `)).first()).toBeVisible();
  await expect(page.getByText(/^Owner you · /)).toBeVisible();
  const activity = page.getByRole('button', {
    name: new RegExp(`^${escapePattern(target.activity)}, `),
  });
  await expect(activity).toBeVisible();
  await expect(activity).toBeEnabled();
  return activity;
}

async function openTask(page: Page, target: Target) {
  await page.goto(app);
  await signIn(page, target);
  await page.getByRole('button', { name: /choose a subject$/ }).click();
  await page
    .getByRole('navigation', { name: 'The household' })
    .getByRole('button', { name: /^Work/ })
    .click();
  const link = page.getByRole('link', { name: target.title, exact: true });
  await expect(link).toHaveAttribute('href', taskHash(target));

  const start = performance.now();
  const [{ response, responseMs }] = await Promise.all([
    page.waitForResponse(taskPath(target)).then((response) => ({
      response,
      responseMs: Math.round(performance.now() - start),
    })),
    link.click(),
  ]);
  expect(response.status()).toBe(200);
  const { task, layers } = await response.json();
  expect(task?.number === target.number && task.title === target.title).toBe(true);
  const activities = layers
    .flat()
    .filter(
      (a: { name: string | null; type: string }) => (a.name?.trim() || a.type) === target.activity,
    );
  expect(activities.length).toBe(1);
  expect(activities[0].binding?.words === target.words).toBe(true);
  const activity = await verifyTask(page, target);
  return { activity, responseMs, usableMs: Math.round(performance.now() - start) };
}

// Watch across the account switch, including brief renders and later channel frames.
async function watchForDisclosure(page: Page, marker: string) {
  let disclosed = false;
  const checks: Promise<void>[] = [];
  page.on('response', (response) => {
    if (!new URL(response.url()).pathname.startsWith('/v1/') || response.status() === 204) return;
    checks.push(
      response.text().then(
        (body) => {
          disclosed ||= body.includes(marker);
        },
        () => {
          disclosed = true;
        }, // An unreadable response cannot prove isolation.
      ),
    );
  });
  page.on('websocket', (socket) =>
    socket.on('framereceived', ({ payload }) => {
      disclosed ||= payload.toString().includes(marker);
    }),
  );
  await page.evaluate((title) => {
    new MutationObserver((records) => {
      if (
        records.some(
          (record) =>
            [...record.addedNodes].some((node) => node.textContent?.includes(title)) ||
            record.target.textContent?.includes(title),
        )
      )
        document.documentElement.dataset.disclosed = 'true';
    }).observe(document, { childList: true, characterData: true, subtree: true });
  }, marker);
  return async () => {
    const clean = await page.evaluate(
      (title) =>
        !document.documentElement.dataset.disclosed &&
        ![
          document.body.textContent,
          JSON.stringify(localStorage),
          JSON.stringify(sessionStorage),
          JSON.stringify(history.state),
        ].some((value) => value?.includes(title)),
      marker,
    );
    await Promise.all(checks);
    expect(
      clean && !disclosed,
      'prior task absent from rendering, storage, history, responses and frames',
    ).toBe(true);
  };
}

test('J01 sign in, follow Work link, reload and revisit signed out', async ({ page }) => {
  const target = fixtures.small;
  await openTask(page, target);
  await page.reload();
  await verifyTask(page, target);
  await signOut(page);
  const assertPrivate = await watchForDisclosure(page, target.title);
  await page.goBack();
  await expect(page.getByRole('button', { name: 'Sign in' })).toBeVisible();
  await assertPrivate();
  await page.goto(app + taskHash(target));
  await expect(page.getByRole('button', { name: 'Sign in' })).toBeVisible();
  expect(await status(page, taskPath(target))).toBe(401);
  await assertPrivate();
});

for (const size of ['small', 'aged'] as const) {
  test(`J02 ${size} task and binding`, async ({ page }, info) => {
    const target = fixtures[size];
    const { activity, responseMs, usableMs } = await openTask(page, target);
    info.annotations.push(
      { type: `${size}_response_ms`, description: String(responseMs) },
      { type: `${size}_ms`, description: String(usableMs) },
    );
    await activity.click();
    const verifyBinding = async () => {
      await expect(page.getByRole('heading', { name: target.activity, exact: true })).toBeVisible();
      const facts = page.getByRole('region', { name: 'Where it stands' });
      await expect(
        facts.getByText(new RegExp(`^${escapePattern(target.words)}(?:$| \\()`)),
      ).toBeVisible();
    };
    await verifyBinding();
    await page.reload();
    await verifyBinding();
    expect(usableMs).toBeLessThanOrEqual(5000);
  });
}

function status(page: Page, path: string) {
  return page.evaluate(async (path) => (await fetch(path)).status, path);
}

// Use the browser's own session. The socket token never leaves the page.
function join(page: Page, household: string) {
  return page.evaluate(async (id) => {
    const response = await fetch('/v1/me/socket-token', { method: 'POST' });
    if (response.status !== 201) throw new Error('Socket token unavailable');
    const url = new URL('/socket/websocket', location.href);
    url.protocol = 'wss:';
    url.searchParams.set('vsn', '2.0.0');
    url.searchParams.set('token', (await response.json()).token);
    const socket = new WebSocket(url);
    const topic = 'house:' + id;
    try {
      return await new Promise<string>((resolve, reject) => {
        socket.onopen = () => socket.send(JSON.stringify(['1', '1', topic, 'phx_join', {}]));
        socket.onmessage = (event) => {
          const [, ref, channel, name, reply] = JSON.parse(event.data);
          if (channel === topic && ref === '1' && name === 'phx_reply') {
            resolve(
              reply.status === 'error' && reply.response.reason === 'not a member'
                ? 'denied'
                : reply.status,
            );
          }
        };
        socket.onclose = () => reject(new Error('Socket closed before join reply'));
      });
    } finally {
      socket.close();
    }
  }, household);
}

test('J06 same browser, different household denies prior task, journal and channel', async ({
  page,
}) => {
  const { small, aged } = fixtures;
  await openTask(page, small);
  const { household, resident } = await page.evaluate(async (path) => {
    const overview = await (await fetch(path)).json();
    const me = await (await fetch('/v1/me')).json();
    return { household: overview.household_id, resident: me.residents[0] };
  }, queue);
  const journal = `/v1/residents/${encodeURIComponent(resident)}/journal`;
  expect(await status(page, journal)).toBe(200);
  expect(await join(page, household)).toBe('ok');
  await signOut(page);
  const assertPrivate = await watchForDisclosure(page, small.title);
  // Sign out reloads in place. Signing in again follows the prior deep link.
  const [foreign] = await Promise.all([page.waitForResponse(taskPath(small)), signIn(page, aged)]);
  expect(foreign.status()).toBe(404);
  await expect(page.getByText(`Task #${small.number} was not found.`)).toBeVisible();
  expect(await status(page, journal)).toBe(404);
  expect(await join(page, household)).toBe('denied');
  await assertPrivate();
  await page.goto(app + taskHash(aged));
  await verifyTask(page, aged);
  await assertPrivate();
});
