import { test, expect, type Page } from '@playwright/test';
import type { Role } from '../app/data';

const button = (page: Page, name: string) => page.getByRole('button', { name, exact: true });
const inside = (page: Page, name: string) => page.locator('main').getByRole('button', { name, exact: true });
const menu = async (page: Page) => {
  // After a reload the desktop and mobile controls may both be absent until hydration.
  await page
    .locator('header button.mobile:visible, header .profile button[aria-expanded]:visible')
    .first()
    .click();
  await expect(page.locator('aside')).toBeVisible();
};
async function as(page: Page, role: Role) {
  await page.locator('header select.demo:visible, header button.mobile:visible').first().waitFor();
  if (!(await page.locator('header select.demo').isVisible())) await menu(page);
  await page.locator('select.demo:visible').first().selectOption(role);
  await expect(page.locator('aside')).toBeHidden();
  await expect(page.locator('main')).toBeVisible();
}
async function fits(page: Page) {
  await expect
    .poll(() =>
      page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth),
    )
    .toBeLessThanOrEqual(1);
}
test.beforeEach(async ({ page }) => {
  await page.goto('/');
  // Gate every user action on the demo role picker, including on small screens.
  await expect(page.locator('select.demo').first()).toBeAttached({ timeout: 65000 });
  await expect(page.getByRole('heading', { name: 'Lakshmi Fuels' })).toBeVisible();
});
test('owner reviews a paper register, corrects a mismatch and keeps practice data local', async ({
  page,
}) => {
  await menu(page);
  await button(page, 'Paper books').click();
  await inside(page, 'Try a sample book').click();
  await inside(page, 'Review opening balances').click();
  await expect(page.getByText('Matched', { exact: true })).toBeVisible();
  await expect(page.locator('main')).toContainText('₹8,000 + ₹45');
  await expect(inside(page, 'Post opening books')).toHaveCount(0);
  await fits(page);
  await page.getByLabel('Paper interest due ₹').fill('44');
  await inside(page, 'Review opening balances').click();
  await expect(page.getByText('Check balance or limit', { exact: true })).toBeVisible();
  await page.getByLabel('Paper interest due ₹').fill('45');
  const [download] = await Promise.all([page.waitForEvent('download'), inside(page, 'Save draft').click()]);
  await inside(page, 'New blank draft').click();
  await page.getByLabel('Open draft or register JSON').setInputFiles(await download.path());
  await inside(page, 'Review opening balances').click();
  await expect(page.getByText('Matched', { exact: true })).toBeVisible();
  await page.getByLabel('Station books').selectOption('1');
  await expect(page.getByLabel('Supplier', { exact: true })).toHaveValue('Sample depot');
  await fits(page);
  await as(page, 'MANAGER');
  await menu(page);
  await expect(button(page, 'Paper books')).toHaveCount(0);
});

test('the owner can read a page locally and choose written interest without adding a calculated charge', async ({
  page,
}) => {
  await menu(page);
  await button(page, 'Paper books').click();
  await inside(page, 'Try a sample book').click();
  const file = page.getByLabel('Photo or PDF');
  const image = await page.locator('main h1, main h2').first().screenshot();
  await file.setInputFiles({ name: 'page.png', mimeType: 'image/png', buffer: image });
  const photo = page.getByRole('img', { name: 'Book page' });
  await expect(photo).toBeVisible();
  await expect(photo).toHaveAttribute('src', /^blob:/);
  await inside(page, 'Close page').click();
  await file.setInputFiles({
    name: 'register.pdf',
    mimeType: 'application/pdf',
    buffer: Buffer.from('%PDF-1.4\n%%EOF'),
  });
  await expect(page.getByRole('link', { name: 'Open PDF in new tab' })).toHaveAttribute('href', /^blob:/);
  await inside(page, 'Close page').click();
  await page.getByLabel('Past interest').selectOption('recorded');
  // No interest was written on the two sample rows.
  await page.getByLabel('Paper interest due ₹').fill('0');
  await inside(page, 'Review opening balances').click();
  await expect(page.getByText('Matched', { exact: true })).toBeVisible();
  await expect(page.locator('main')).toContainText('₹8,000 + ₹0');
  await expect(inside(page, 'Post opening books')).toHaveCount(0);
  await fits(page);
});
