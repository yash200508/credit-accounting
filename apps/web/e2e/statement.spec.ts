import { test, expect } from '@playwright/test';
import { readFile } from 'node:fs/promises';

test('a customer can download monthly and full ledgers independently of recent activity', async ({
  page,
}) => {
  await page.goto('/');
  await expect(page.locator('select.demo').first()).toBeAttached({ timeout: 65000 });
  if (!(await page.locator('header select.demo').isVisible()))
    await page.locator('header button.mobile:visible').click();
  await page.locator('select.demo:visible').first().selectOption('CUSTOMER');
  const button = (name: string) => page.getByRole('button', { name, exact: true });
  await button('My account').click();
  await button('Statement').click();
  const panel = page.getByRole('region', { name: 'Statements' });
  await expect(panel).toContainText('Opening balance');
  await button('Previous month').click();
  await expect(button('Next month')).toBeEnabled();
  await button('Next month').click();
  for (const file of ['monthly', 'full ledger']) {
    if (file === 'full ledger') await button('Full ledger').click();
    const [download] = await Promise.all([
      page.waitForEvent('download'),
      button('Download ' + file + ' CSV').click(),
    ]);
    const csv = await readFile(await download.path(), 'utf8');
    expect(csv).toContain('Closing balance');
    expect(csv).toContain('Interest credit');
    if (file === 'full ledger') expect(csv).toContain('Fuel purchase');
  }
  expect(
    await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth),
  ).toBeLessThanOrEqual(1);
});
