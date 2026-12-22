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
  await expect(page.locator('main')).toContainText('Annual rate after transfer · 18.25%');
  await page.getByLabel('Paper interest due ₹').fill('44');
  const discard = page.waitForEvent('dialog').then(async (dialog) => {
    const message = dialog.message();
    await dialog.dismiss();
    return message;
  });
  await button(page, 'Accounts').first().click();
  expect(await discard).toContain('Discard the unsaved');
  await expect(page.getByLabel('Paper interest due ₹')).toHaveValue('44');
  await inside(page, 'Review opening balances').click();
  await expect(page.getByText('Check balance or limit', { exact: true })).toBeVisible();
  await page.getByLabel('Paper interest due ₹').fill('45');
  const [download] = await Promise.all([page.waitForEvent('download'), inside(page, 'Save draft').click()]);
  await inside(page, 'New blank draft').click();
  await page.getByLabel('Open saved draft').setInputFiles(await download.path());
  await inside(page, 'Review opening balances').click();
  await expect(page.getByText('Matched', { exact: true })).toBeVisible();
  await expect(page.getByLabel('Station books')).toHaveCount(0);
  await expect(page.getByLabel('Cash on hand ₹')).toHaveCount(0);
  await expect(inside(page, 'Import customer accounts')).toHaveCount(0);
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
  await inside(page, 'Photo / PDF').click();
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

test('accounts lets managers review opening balances and partial history without posting', async ({
  page,
}) => {
  await as(page, 'MANAGER');
  await button(page, 'Accounts').first().click();
  await inside(page, 'Import old customer accounts').click();
  await inside(page, 'Opening balance only').click();
  await expect(page.getByLabel('Old account no.')).toHaveCount(0);
  await page.getByLabel('Customer name').fill('Sample customer');
  await page.getByLabel('Address', { exact: true }).fill('Test Street 4');
  await page.getByLabel('Book and page').fill('Page 3');
  await page.getByLabel('Opening date').fill('2025-01-12');
  await page.getByLabel('Opening principal ₹').fill('1000');
  await page.getByLabel('Opening interest ₹').fill('25');
  await page.getByLabel('Credit limit ₹').fill('5000');
  await page.getByLabel('Paper principal due ₹').fill('1000');
  await page.getByLabel('Paper interest due ₹').fill('25');
  await page.getByLabel('Opening principal ₹').fill('1100');
  await inside(page, 'Review opening balances').click();
  await expect(page.getByText('Check balance or limit', { exact: true })).toBeVisible();
  await expect(page.getByLabel('Paper principal due ₹')).toHaveValue('1000');
  await page.getByLabel('Opening principal ₹').fill('1000');
  await inside(page, 'Review opening balances').click();
  await expect(page.getByText('Matched', { exact: true })).toBeVisible();
  await expect(page.locator('main')).toContainText('₹1,000 + ₹25');
  await expect(page.locator('main')).toContainText('owner to review');
  await expect(inside(page, 'Import customer accounts')).toHaveCount(0);
  await inside(page, 'Partial history').click();
  await inside(page, 'Add transaction').click();
  await page.getByLabel('Entry date').fill('2025-01-20');
  await page.getByLabel('Entry type').selectOption('WAIVER');
  await page.getByLabel('Amount ₹', { exact: true }).fill('5');
  await page.getByLabel('Reference or page').fill('W3');
  await page.getByLabel('Paper interest due ₹').fill('20');
  await inside(page, 'Review opening balances').click();
  await expect(page.getByText('Matched', { exact: true })).toBeVisible();
  await expect(page.locator('main')).toContainText('₹1,000 + ₹20');
  await fits(page);
});

for (const format of ['Excel', 'CSV'])
  test(format + ' file reviews all three types locally', async ({ page }) => {
    await menu(page);
    await button(page, 'Paper books').click();
    await inside(page, 'Excel / CSV').click();
    const [file] = await Promise.all([page.waitForEvent('download'), inside(page, format).click()]);
    await page.getByLabel('Choose Excel or CSV').setInputFiles({
      name: file.suggestedFilename(),
      mimeType:
        format === 'Excel' ? 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' : 'text/csv',
      buffer: await (await import('node:fs/promises')).readFile(await file.path()),
    });
    await expect(page.getByLabel('Select a customer')).toBeVisible();
    await inside(page, 'Review opening balances').click();
    await expect(page.getByText('Matched', { exact: true })).toHaveCount(3);
    await expect(page.locator('main')).toContainText('₹12,595');
    await page.getByLabel('Select a customer').selectOption('1');
    await expect(inside(page, 'Opening balance only')).toHaveAttribute('aria-pressed', 'true');
    await page.getByLabel('Select a customer').selectOption('2');
    await expect(inside(page, 'Partial history')).toHaveAttribute('aria-pressed', 'true');
    await fits(page);
    await expect(inside(page, 'Import customer accounts')).toHaveCount(0);
  });
