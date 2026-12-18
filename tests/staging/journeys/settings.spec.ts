import AxeBuilder from '@axe-core/playwright';
import { test, expect } from '../browser.js';
import { fixtures } from '../manifest.js';
import { app, signIn } from './account.js';

test('J09 device theme persists and settings remain keyboard accessible on a narrow screen', async ({
  page,
}) => {
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto(app);
  await signIn(page, fixtures.small);
  const settings = page.getByRole('button', { name: 'Settings', exact: true });
  const sheet = page.getByRole('dialog', { name: 'Theme' });
  const ground = sheet.getByLabel('The ground', { exact: true });
  const device = sheet.getByRole('checkbox', { name: 'Just on this device' });
  const openTheme = async () => {
    await settings.focus();
    await page.keyboard.press('Enter');
    const dialog = page.getByRole('dialog', { name: 'Settings' });
    await expect(dialog).toBeVisible();
    const theme = dialog.getByRole('button', { name: /^Theme\b/ });
    for (let i = 0; i < 40 && !(await theme.evaluate((el) => el === document.activeElement)); i++) {
      await page.keyboard.press('Tab');
    }
    await expect(theme).toBeFocused();
    await page.keyboard.press('Enter');
    await expect(ground).toBeVisible();
  };
  await openTheme();
  const changed = (await ground.inputValue()) === '#101018' ? '#0a0a10' : '#101018';
  await device.check();
  await ground.fill(changed);
  const save = sheet.getByRole('button', { name: 'Keep on this device' });
  await save.click();
  await expect(sheet.getByText('Kept.', { exact: true })).toBeVisible();
  const audit = await new AxeBuilder({ page })
    .include('[role="dialog"]')
    .withRules([
      'button-name',
      'label',
      'aria-dialog-name',
      'aria-valid-attr-value',
      'aria-required-attr',
      'tabindex',
    ])
    .analyze();
  expect(audit.passes.length).toBeGreaterThan(0);
  expect(audit.violations.map((v) => v.id)).toEqual([]);
  expect(await sheet.evaluate((el) => el.scrollWidth <= el.clientWidth + 1)).toBe(true);
  await page.keyboard.press('Escape');
  await expect(sheet).toBeHidden();
  await expect(settings).toBeFocused();
  await page.reload();
  await openTheme();
  await expect(device).toBeChecked();
  await expect(ground).toHaveValue(changed);
});
