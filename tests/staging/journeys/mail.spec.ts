import type { Page } from '@playwright/test';
import { test, expect } from '../browser.js';
import { fixtures } from '../manifest.js';
import { app, signIn } from './account.js';

const mail = app + '#/r/fixture-small/chat/mail';
const body = 'The blue envelope arrived.';

async function readMessage(page: Page) {
  await expect(page).toHaveURL(mail);
  const thread = page.getByRole('article', { name: 'Thread with sender@oneiroi.invalid' });
  await expect(
    thread.getByText(/#1 · fixture · from .* · unread · sender not verified/),
  ).toBeVisible();
  await thread.getByText('Synthetic outside message', { exact: true }).click();
  await expect(thread.getByText(body)).toBeVisible();
}

test('J07 open Mail, follow a message citation and revisit in another tab and on reload', async ({
  page,
  context,
}) => {
  await page.goto(app + '#/r/fixture-small/chat');
  await signIn(page, fixtures.small);
  await page.getByRole('radio', { name: 'Mail', exact: true }).click();
  await readMessage(page);

  const letter = page.getByRole('article', { name: 'Mail thread #1' });
  await letter.locator('summary').filter({ hasText: 'Synthetic handoff' }).click();
  await letter.getByRole('button', { name: 'message/1' }).click();
  const peek = page.getByLabel('Peek: message/1');
  await expect(peek).toContainText(body);
  await expect(peek).toContainText('sender@oneiroi.invalid');

  // The witness's follow leaves the resident's unread mark intact (xenia#25).
  const second = await context.newPage();
  await second.goto(mail);
  await readMessage(second);
  await second.close();
  await page.reload();
  await readMessage(page);
});
