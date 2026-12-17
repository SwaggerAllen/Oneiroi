import type { Page } from '@playwright/test';
import { expect } from '../browser.js';
import type { fixtures } from '../manifest.js';

type Target = typeof fixtures.small;
export const app = '/client/index.html';

export async function signIn(page: Page, target: Target) {
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  const form = page.locator('form').filter({ has: page.getByLabel('Password', { exact: true }) });
  await form.getByLabel('Email').fill(target.email);
  await form.getByLabel('Password').fill(target.password);
  await form.getByRole('button', { name: 'Sign in' }).click();
  await expect(page.getByRole('button', { name: /choose a subject$/ })).toBeVisible();
}
