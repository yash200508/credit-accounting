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

test('the installable sample reopens offline with only static files cached', async ({ page, context }) => {
  const manifest = await page.evaluate(async () => {
    const link = document.querySelector<HTMLLinkElement>('link[rel=manifest]')!;
    const response = await fetch(link.href);
    const data = await response.json();
    const sizes = await Promise.all(
      data.icons.map(async (icon: { src: string }) => {
        const image = new Image();
        image.src = icon.src;
        await image.decode();
        return [image.naturalWidth, image.naturalHeight];
      }),
    );
    return { display: data.display, start: data.start_url, scope: data.scope, sizes };
  });
  expect(manifest).toEqual({
    display: 'standalone',
    start: '/',
    scope: '/',
    sizes: [
      [192, 192],
      [512, 512],
    ],
  });
  await expect.poll(() => page.evaluate(() => !!navigator.serviceWorker.controller)).toBe(true);
  const cacheContents = () =>
    page.evaluate(async () => {
      const names = await caches.keys();
      const urls = (await Promise.all(names.map(async (name) => (await caches.open(name)).keys()))).flat();
      return urls.map((req) => req.url).sort();
    });
  const initial = await cacheContents();
  expect(initial).toContain(new URL('/', page.url()).href);
  for (const src of initial) {
    const url = new URL(src);
    expect(url.origin).toBe(new URL(page.url()).origin);
    expect(url.search).toBe('');
    expect(url.pathname).toMatch(
      /^\/(?:|manifest\.webmanifest|[\w-]+\.(?:png|svg|woff2)|_next\/static\/.+\.(?:js|css|woff2))$/,
    );
  }
  await as(page, 'CUSTOMER');
  await page.locator('.alertRecord').first().click();
  await inside(page, 'Approve ₹5,000').click();
  await expect(page.locator('main')).toContainText('₹28,200');
  await context.setOffline(true);
  await page.reload();
  await expect(page.locator('main')).toContainText('Offline demo');
  await as(page, 'CUSTOMER');
  await expect(page.locator('main')).toContainText('₹33,200');
  expect(await cacheContents()).toEqual(initial);
  await fits(page);
});

test('ZXing scans the issued driver QR through a simulated camera', async ({ page }) => {
  await as(page, 'DRIVER');
  await button(page, 'My QR').first().click();
  page.once('dialog', (dialog) => dialog.accept());
  await inside(page, 'Issue new QR').click();
  const svg = page.locator('main svg[viewBox][width="222"]');
  await expect(svg).toBeVisible();
  // Only simulate camera hardware. Both the displayed QR and the decoder are real.
  await svg.evaluate(async (qr) => {
    const copy = qr.cloneNode(true) as SVGSVGElement;
    const pixels = copy.viewBox.baseVal.width * 10;
    copy.setAttribute('width', String(pixels));
    copy.setAttribute('height', String(pixels));
    const image = new Image();
    image.src =
      'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(new XMLSerializer().serializeToString(copy));
    await image.decode();
    const video = document.createElement('canvas');
    video.height = video.width = pixels + 100;
    const ctx = video.getContext('2d')!;
    Object.defineProperty(navigator.mediaDevices, 'getUserMedia', {
      value: async () => {
        let frame = 0;
        const draw = () => {
          ctx.fillStyle = 'white';
          ctx.fillRect(0, 0, video.width, video.height);
          // Vary the angle and distance as a physical phone would.
          ctx.save();
          ctx.translate(video.width / 2, video.height / 2);
          ctx.rotate(Math.sin(frame++ / 5) * 0.15);
          const width = pixels - (frame % 8) * 10;
          ctx.drawImage(image, -width / 2, -width / 2, width, width);
          ctx.restore();
        };
        draw();
        const stream = video.captureStream(10);
        const timer = setInterval(() => {
          if (!stream.active) clearInterval(timer);
          else draw();
        }, 100);
        return stream;
      },
    });
  });
  await as(page, 'ATTENDANT');
  await button(page, 'Sales').click();
  await inside(page, 'New sale').click();
  await page.getByLabel('Payment method').selectOption('CREDIT');
  await inside(page, 'Scan QR with camera').click();
  await expect(page.getByLabel('Vehicle number')).toBeVisible();
  await expect(page.locator('main')).toContainText('Arjun Rao');
  await expect(page.locator('main video')).toHaveCount(0);
});

test('owner totals, recent bills, stock and report download', async ({ page }) => {
  const main = page.locator('main');
  for (const text of ['₹1,86,420', '₹34,800', '₹4,28,500', '6,800 L', '4,200 L'])
    await expect(main).toContainText(text);
  await fits(page);
  await menu(page);
  await page.locator('aside').getByRole('button', { name: 'Fuel stock' }).click();
  await expect(inside(page, 'Add nozzle')).toBeVisible();
  await expect(main).toContainText('Reorder soon');
  await fits(page);
  await button(page, 'Reports').click();
  await expect(main).toContainText('Bills and collections match station totals');
  await expect(inside(page, 'Close today')).toBeDisabled();
  const csv = page.waitForEvent('download');
  await inside(page, 'Daily totals CSV').click();
  expect((await csv).suggestedFilename()).toMatch(/\.csv$/);
  await fits(page);
});

test('Telugu and dark mode persist, system mode follows device, demo push stays local', async ({ page }) => {
  await menu(page);
  await page.locator('aside').getByRole('button', { name: 'Settings & alerts' }).click();
  await inside(page, 'Enable on this device').click();
  await expect(inside(page, 'Turn off')).toBeVisible();
  await inside(page, 'Turn off').click();
  await expect(inside(page, 'Turn off')).toBeHidden();
  await page.emulateMedia({ colorScheme: 'dark' });
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');
  await inside(page, 'Light').click();
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'light');
  await inside(page, 'Dark').click();
  await page.getByLabel('App language').selectOption('te');
  await expect(page.locator('html')).toHaveAttribute('lang', 'te');
  await expect(page.locator('main')).toContainText('సెట్టింగ్‌లు');
  await fits(page);
  await page.emulateMedia({ colorScheme: 'light' });
  await page.reload();
  await expect(page.locator('html')).toHaveAttribute('lang', 'te');
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');
  await expect(page.locator('main')).toContainText('నేటి అమ్మకాలు');
  await fits(page);
  for (const role of ['MANAGER', 'ATTENDANT', 'CUSTOMER', 'DRIVER', 'OWNER'] as const) {
    await as(page, role);
    await expect(page.locator('header select.demo')).toHaveValue(role);
    await expect(page.locator('html')).toHaveAttribute('lang', 'te');
    await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');
    await expect(page.locator('main')).toContainText(/[\u0c00-\u0c7f]/);
    await fits(page);
  }
});

test('request expiry refreshes lists, badges and actions without reloading', async ({ page }) => {
  await page.clock.install({ time: new Date('2026-12-18T17:45:00+05:30') });
  await page.reload();
  await as(page, 'CUSTOMER');
  await page.locator('header .bell').click();
  const first = page.locator('main .record').first();
  await expect(first).toContainText('Awaiting approval');
  await expect(page.locator('header .bell i')).toHaveCount(1);
  await page.clock.fastForward(273_000);
  await expect(first).toContainText('Expired');
  await expect(page.locator('header .bell i')).toHaveCount(0);
  await first.click();
  await expect(page.locator('main')).toContainText('Expired');
  await expect(page.locator('main')).not.toContainText('00:00');
  await expect(inside(page, 'Approve ₹5,000')).toHaveCount(0);
  await expect(inside(page, 'Decline request')).toHaveCount(0);
  await inside(page, 'Back').click();
  await expect(first).toContainText('Expired');
  await button(page, 'My account').click();
  await expect(page.locator('.alertRecord')).toHaveCount(0);
});

test('approved credit is released on expiry and the attendant cannot start filling', async ({ page }) => {
  await page.clock.install({ time: new Date('2026-12-18T17:45:00+05:30') });
  await page.reload();
  await as(page, 'CUSTOMER');
  await page.locator('.alertRecord').first().click();
  await inside(page, 'Approve ₹5,000').click();
  await expect(page.locator('main')).toContainText('₹28,200');
  await page.clock.fastForward(273_000);
  await expect(page.locator('main')).toContainText('₹33,200');
  await as(page, 'ATTENDANT');
  const first = page.locator('main .record').first();
  await expect(first).toContainText('Expired');
  await first.click();
  await expect(inside(page, 'Start dispensing')).toHaveCount(0);
});

test('driver QR, attendant request, customer approval and actual credit charge', async ({ page }) => {
  const main = page.locator('main');
  await as(page, 'DRIVER');
  await expect(main).not.toContainText('Outstanding');
  await button(page, 'My QR').first().click();
  page.once('dialog', (dialog) => dialog.accept());
  await inside(page, 'Issue new QR').click();
  await expect(inside(page, 'Replace code')).toBeVisible();
  await expect(main).not.toContainText('₹33,200');
  await as(page, 'ATTENDANT');
  await expect(button(page, 'Accounts')).toHaveCount(0);
  await button(page, 'Sales').click();
  await inside(page, 'New sale').click();
  await page.getByLabel('Payment method').selectOption('CREDIT');
  await inside(page, 'Use demo driver QR').click();
  await inside(page, '₹5,000').click();
  await page.getByLabel('Vehicle number').fill('X');
  await expect(inside(page, 'Request approval')).toBeDisabled();
  await expect(main).toContainText('Invalid vehicle number');
  await page.getByLabel('Vehicle number').fill('ap 16 ab 7788');
  await expect(page.getByLabel('Vehicle number')).toHaveValue('AP 16 AB 7788');
  await fits(page);
  await inside(page, 'Request approval').click();
  await expect(main).toContainText('Awaiting approval');
  await expect(inside(page, 'Approve ₹5,000')).toHaveCount(0);
  await as(page, 'CUSTOMER');
  if (
    !(await main
      .getByRole('button', { name: /AP 16 AB 7788/ })
      .first()
      .isVisible())
  ) {
    await button(page, 'Requests').first().click();
  }
  await main
    .getByRole('button', { name: /AP 16 AB 7788/ })
    .first()
    .click();
  await expect(main).toContainText('₹33,200');
  await fits(page);
  await inside(page, 'Approve ₹5,000').click();
  await expect(main).toContainText('₹28,200');
  await as(page, 'ATTENDANT');
  await main
    .getByRole('button', { name: /AP 16 AB 7788/ })
    .first()
    .click();
  await inside(page, 'Start dispensing').click();
  await inside(page, '6').click();
  await inside(page, '0').click();
  await expect(main.getByRole('button', { name: /Create bill for/ })).toBeDisabled();
  await inside(page, 'Delete').click();
  await inside(page, 'Delete').click();
  await inside(page, '5').click();
  await inside(page, '0').click();
  const accepted = page.waitForEvent('dialog');
  const submit = inside(page, 'Create bill for ₹4,800').click();
  const dialog = await accepted;
  const prompt = dialog.message();
  await dialog.accept();
  await submit;
  expect(prompt).toContain('₹4,800');
  await expect(page.getByRole('heading', { name: 'Fuel receipt' })).toBeVisible();
  await expect(main).toContainText('₹200');
  await expect(main).not.toContainText('Available credit');
  await fits(page);
  await as(page, 'OWNER');
  await expect(main).toContainText('₹1,91,220');
  await expect(main).toContainText('₹4,33,300');
});

test('walk-in sale requires confirmation, updates stock and prints the right amount', async ({ page }) => {
  await button(page, 'Sales').click();
  await inside(page, 'New sale').click();
  await inside(page, 'Litres').click();
  await inside(page, '1').click();
  await inside(page, '0').click();
  const charge = inside(page, 'Create bill for ₹1,060');
  const plate = page.getByLabel('Vehicle number');
  await plate.fill('X');
  await expect(charge).toBeDisabled();
  await plate.fill('24 BH 1234 AA');
  await expect(charge).toBeEnabled();
  await plate.fill('');
  page.once('dialog', (dialog) => dialog.dismiss());
  await charge.click();
  await expect(charge).toBeVisible();
  page.once('dialog', (dialog) => dialog.accept());
  await charge.click();
  await expect(page.getByRole('heading', { name: 'Fuel receipt' })).toBeVisible();
  await expect(page.locator('main')).toContainText('₹1,060');
  await inside(page, 'Done').click();
  await expect(page.locator('main')).toContainText('₹1,87,480');
  await expect(page.locator('main')).toContainText('6,790 L');
});

test('only the owner clears an attendant cash discrepancy before day close', async ({ page }) => {
  const main = page.locator('main');
  await as(page, 'ATTENDANT');
  await inside(page, 'Shift handover').click();
  await inside(page, 'Submit handover').click();
  await page.getByLabel('Closing meter (L)').fill('25225');
  await page.getByLabel('Counted cash (₹)').fill('18300');
  page.once('dialog', (dialog) => dialog.accept());
  await inside(page, 'Save').click();
  await expect(main).toContainText('Owner review required');
  await expect(main).toContainText('₹200');
  await as(page, 'MANAGER');
  await menu(page);
  await page.locator('aside').getByRole('button', { name: 'Shifts', exact: true }).click();
  await expect(main).toContainText('Owner review required');
  await expect(inside(page, 'Accept difference & close')).toHaveCount(0);
  await fits(page);
  await as(page, 'OWNER');
  await menu(page);
  await page.locator('aside').getByRole('button', { name: 'Shifts', exact: true }).click();
  page.once('dialog', (dialog) => dialog.accept());
  await inside(page, 'Accept difference & close').click();
  await expect(inside(page, 'Accept difference & close')).toHaveCount(0);
  await button(page, 'Reports').click();
  page.once('dialog', (dialog) => dialog.accept());
  await inside(page, 'Close today').click();
  await expect(main).toContainText('Day closed');
});

test('owner pauses and restores station access, manager cannot change it', async ({ page }) => {
  await menu(page);
  await button(page, 'Team & access').click();
  await page.getByRole('searchbox', { name: 'Find a member' }).fill('Deepa');
  const person = page.getByRole('listitem').filter({ hasText: 'Deepa Rao' });
  for (const action of ['Pause access', 'Restore access']) {
    await person.getByRole('button', { name: action }).click();
    const dialog = page.getByRole('dialog');
    await expect(dialog).toContainText('Deepa Rao');
    await dialog.getByRole('button', { name: action }).click();
    await expect(person).toContainText(action === 'Pause access' ? 'Paused' : 'Active');
  }
  await fits(page);
  await as(page, 'MANAGER');
  await menu(page);
  await button(page, 'Team & access').click();
  await expect(page.getByRole('heading', { name: 'Station team' })).toBeVisible();
  await expect(page.getByRole('heading', { name: 'Station access' })).toHaveCount(0);
});

test('owner creates an account, changes its terms and manages driver access', async ({ page }) => {
  const main = page.locator('main');
  await button(page, 'Accounts').click();
  await inside(page, 'Add customer').click();
  await page.getByLabel('Full name').fill('Demo Tanker Services');
  await page.getByLabel('Phone number').fill('+12025550180');
  await page.getByLabel('Credit limit (₹)').fill('12500');
  await inside(page, 'Save').click();
  await expect(main.getByRole('heading', { name: 'Demo Tanker Services' })).toBeVisible();
  await expect(main).toContainText('₹12,500');

  await inside(page, 'Credit terms').click();
  await page.getByLabel('Credit limit (₹)').fill('17200.50');
  await page.getByLabel('Annual interest (%)').fill('9.25');
  await page.getByLabel('Due after (days)').fill('21');
  await page.getByLabel('Grace days').fill('3');
  await inside(page, 'Save').click();
  await expect(main).toContainText('₹17,200.50');
  await inside(page, 'Credit terms').click();
  await expect(page.getByLabel('Annual interest (%)')).toHaveValue('9.25');
  await expect(page.getByLabel('Due after (days)')).toHaveValue('21');
  await expect(page.getByLabel('Grace days')).toHaveValue('3');
  await inside(page, 'Back').click();

  await inside(page, 'Add').click();
  await page.getByLabel('Full name').fill('Demo Operator');
  await page.getByLabel('Phone number').fill('+12025550181');
  await page.getByLabel('Per fill limit').fill('2500');
  await page.getByLabel('Daily limit').fill('7500');
  await inside(page, 'Save').click();
  await expect(main).toContainText('Demo Operator');
  page.once('dialog', (dialog) => dialog.accept());
  await inside(page, 'Disable').click();
  await expect(inside(page, 'Enable')).toBeVisible();
  await fits(page);

  await as(page, 'MANAGER');
  await button(page, 'Accounts').click();
  await main.getByRole('searchbox').fill('2025550180');
  const account = main.getByRole('button', { name: /Demo Tanker Services/ });
  await expect(account).toContainText('₹17,200.50');
  await account.click();
  await expect(inside(page, 'Credit terms')).toHaveCount(0);
  page.once('dialog', (dialog) => dialog.accept());
  await inside(page, 'Enable').click();
  await expect(inside(page, 'Disable')).toBeVisible();
});

test('overpayment explains the excess and lets the owner correct it to a partial payment', async ({
  page,
}) => {
  const main = page.locator('main');
  const openKiran = async () => {
    await button(page, 'Accounts').click();
    await main.getByRole('searchbox').fill('Kiran Logistics');
    await main.getByRole('button', { name: /Kiran Logistics/ }).click();
    await inside(page, 'Record payment').click();
  };
  const switchLanguage = async () => {
    if (await page.locator('header button.mobile').isVisible()) await menu(page);
    await page.locator('button.language:visible').first().click();
    if (await page.locator('aside').isVisible()) await page.locator('aside button.icon').first().click();
  };
  await openKiran();
  const principal = page.getByLabel('Principal paid (₹)');
  const interest = page.getByLabel('Interest paid (₹)');
  const alert = main.getByRole('alert');
  await principal.fill('16800.01');
  await expect(inside(page, 'Save')).toBeDisabled();
  await expect(alert).toContainText('₹16,800.01 exceeds the outstanding balance of ₹16,800');
  await expect(alert).toContainText('₹0.01');
  await switchLanguage();
  await expect(alert).toContainText('మొత్తం బకాయి ₹16,800');
  await expect(inside(page, 'సేవ్ చేయండి')).toBeDisabled();
  await fits(page);
  await switchLanguage();
  await principal.fill('1000.75');
  await interest.fill('0.01');
  await expect(alert).toContainText('Interest payment of ₹0.01 exceeds the interest due of ₹0');
  await expect(inside(page, 'Save')).toBeDisabled();
  await interest.fill('0');
  await expect(alert).toHaveCount(0);
  page.once('dialog', (dialog) => dialog.accept());
  await inside(page, 'Save').click();
  await expect(main.getByRole('heading', { name: 'Payment receipt' })).toBeVisible();
  await expect(main).toContainText('₹1,000.75');
  await inside(page, 'Done').click();
  await expect(main).toContainText('₹35,800.75');
  await openKiran();
  await expect(main).toContainText('₹15,799.25');
  await principal.fill('15799.26');
  await expect(inside(page, 'Save')).toBeDisabled();
  await expect(alert).toContainText('outstanding balance of ₹15,799.25');
  await principal.fill('15799.25');
  await expect(inside(page, 'Save')).toBeEnabled();
});

test('attendant collection checks the scanned balance before accepting a payment', async ({ page }) => {
  await as(page, 'ATTENDANT');
  await inside(page, 'Collect payment').click();
  await inside(page, 'Use demo driver QR').click();
  await expect(page.locator('main')).toContainText('Outstanding balance');
  const principal = page.getByLabel('Principal paid (₹)');
  await principal.fill('20000');
  await expect(inside(page, 'Save')).toBeDisabled();
  await expect(page.locator('main').getByRole('alert')).toContainText('Reduce the payment by ₹3,200');
  await principal.fill('1500');
  page.once('dialog', (dialog) => dialog.accept());
  await inside(page, 'Save').click();
  await expect(page.getByRole('heading', { name: 'Payment receipt' })).toBeVisible();
  await as(page, 'CUSTOMER');
  await expect(page.locator('main')).toContainText('₹15,300');
});

test('UPI repayment is reflected in collections and customer history, never on the driver account', async ({
  page,
}) => {
  const main = page.locator('main');
  await button(page, 'Accounts').click();
  await main.getByRole('searchbox').fill('Kiran Logistics');
  await main.getByRole('button', { name: /Kiran Logistics/ }).click();
  await inside(page, 'Record payment').click();
  await page.getByLabel('Principal paid (₹)').fill('1250.75');
  await page.getByLabel('Payment method').selectOption('UPI');
  await page.getByLabel('Payment reference').fill('DEMO-UPI-90210');
  page.once('dialog', (dialog) => dialog.accept());
  await inside(page, 'Save').click();
  await expect(main.getByRole('heading', { name: 'Payment receipt' })).toBeVisible();
  await expect(main).toContainText('₹1,250.75');
  await expect(main).toContainText('₹34,450.75');
  await inside(page, 'Done').click();
  await expect(main).toContainText('₹36,050.75');
  await expect(main).toContainText('₹4,27,249.25');
  await expect(main).toContainText('₹1,86,420');

  await as(page, 'CUSTOMER');
  await expect(main).toContainText('₹15,549.25');
  await expect(main).toContainText('₹34,450.75');
  await inside(page, 'Repayments').click();
  const payment = main.getByRole('button', { name: /Payment received/ }).filter({ hasText: '₹1,250.75' });
  await expect(payment).toContainText('UPI');
  await payment.click();
  await expect(main.getByRole('heading', { name: 'Payment receipt' })).toBeVisible();
  await expect(main).not.toContainText('DEMO-UPI-90210');
  await as(page, 'DRIVER');
  await expect(main).toContainText('Arjun Rao');
  await expect(main).not.toContainText('₹34,450.75');
  await button(page, 'My bills').click();
  await expect(main).not.toContainText('₹1,250.75');
});

test('delivery increases stock, supplier payment reduces dues and expenses post separately', async ({
  page,
}) => {
  const main = page.locator('main');
  await menu(page);
  await page.locator('aside').getByRole('button', { name: 'Fuel stock' }).click();
  const petrol = main.locator('section').filter({ has: page.getByRole('heading', { name: /P1.*Petrol/ }) });
  await expect(petrol).toContainText('3,400 L');
  await petrol.getByRole('button', { name: 'Record delivery' }).click();
  await expect(page.getByLabel('Nozzle')).toHaveValue('P1');
  await page.getByLabel('Quantity (L)').fill('125.5');
  await page.getByLabel('Supplier').fill('Demo Fuel Depot');
  await page.getByLabel('Amount (₹)').fill('12345.67');
  page.once('dialog', (dialog) => dialog.accept());
  await inside(page, 'Save').click();
  await expect(petrol).toContainText('3,525.5 L');
  await inside(page, 'Suppliers').click();
  const supplier = main
    .locator('div.between')
    .filter({ has: page.getByText('Demo Fuel Depot', { exact: true }) });
  await expect(supplier).toContainText('₹12,345.67');
  await supplier.getByRole('button', { name: 'Record payment' }).click();
  await expect(page.getByLabel('Supplier')).toHaveValue('Demo Fuel Depot');
  await page.getByLabel('Amount (₹)').fill('12345.68');
  await expect(inside(page, 'Save')).toBeDisabled();
  await expect(main.getByRole('alert')).toContainText('supplier balance of ₹12,345.67');
  await page.getByLabel('Amount (₹)').fill('4345.67');
  await page.getByLabel('Payment method').selectOption('BANK');
  page.once('dialog', (dialog) => dialog.accept());
  await inside(page, 'Save').click();
  await expect(supplier).toContainText('₹8,000');

  await inside(page, 'Expense').click();
  await page.getByLabel('Description').fill('Pump hose replacement');
  await page.getByLabel('Amount (₹)').fill('123.45');
  page.once('dialog', (dialog) => dialog.accept());
  await inside(page, 'Save').click();
  await page.getByLabel('Filter by type').selectOption('EXPENSE');
  const table = main.getByRole('table');
  await expect(table.getByRole('row').filter({ hasText: 'Pump hose replacement' })).toContainText('₹123.45');
  const expense = table.getByRole('row').filter({ hasText: 'Pump hose replacement' });
  await expense.getByRole('button', { name: 'Photo' }).click();
  page.once('dialog', (dialog) => dialog.accept());
  const dialog = page.getByRole('dialog');
  await dialog.locator('input[type=file]').setInputFiles('public/icon512.png');
  await expect(dialog.getByRole('img')).toBeVisible();
  await dialog.getByRole('button', { name: 'Close' }).click();
  await expect(table).not.toContainText('Demo Fuel Depot');
  await page.getByLabel('Filter by type').selectOption('SUPPLIER_PAYMENT');
  await expect(table.getByRole('row').filter({ hasText: 'Demo Fuel Depot' })).toContainText('₹4,345.67');
  await fits(page);
  await button(page, 'Reports').click();
  await expect(main).toContainText('₹48,000');
  await expect(main).toContainText('₹673.45');
  await expect(main).toContainText('₹1,72,345.67');
  await expect(main).toContainText('₹1,24,345.67');
});

async function approveAhead(page: Page, driver: boolean) {
  await as(page, 'CUSTOMER');
  await inside(page, 'Approve in advance').click();
  if (driver) await page.getByLabel('Who will collect fuel?').selectOption({ label: 'Arjun Rao' });
  await page.getByLabel('Fuel and nozzle').selectOption('D2');
  await page.getByLabel('Vehicle number').fill('AP 16 XY 9080');
  await page.getByLabel('Maximum amount (₹)').fill('500');
  await page.getByLabel('Valid for (minutes)').fill('14');
  await expect(inside(page, 'Approve one fill')).toBeDisabled();
  await page.getByLabel('Valid for (minutes)').fill('90');
  page.once('dialog', (d) => d.accept());
  await inside(page, 'Approve one fill').click();
  const code = (await page.locator('.fuel-code').innerText()).replaceAll(' ', '');
  expect(code).toMatch(/^[A-F0-9]{16}$/);
  await fits(page);
  await inside(page, 'Done').click();
  await expect(page.locator('main')).toContainText('₹32,700');
  await expect(page.locator('.fuel-code')).toHaveCount(0);
  return code;
}

async function openCreditSale(page: Page) {
  await as(page, 'ATTENDANT');
  await button(page, 'Sales').click();
  await inside(page, 'New sale').click();
  await page.getByLabel('Payment method').selectOption('CREDIT');
}

async function useApproval(page: Page) {
  await expect(inside(page, 'Request approval')).toHaveCount(0);
  await page.getByLabel('Confirm vehicle number').fill('AP 16 XY 9081');
  const start = inside(page, 'Use approval and start dispensing');
  await expect(start).toBeDisabled();
  await page.getByLabel('Confirm vehicle number').fill('ap 16 xy 9080');
  await fits(page);
  await start.click();
  await inside(page, '6').click();
  await expect(inside(page, 'Create bill for ₹576')).toBeDisabled();
  await inside(page, 'Delete').click();
  await inside(page, '4').click();
  page.once('dialog', (dialog) => dialog.accept());
  await inside(page, 'Create bill for ₹384').click();
  await expect(page.locator('main')).toContainText('₹116');
  await as(page, 'CUSTOMER');
  await expect(page.locator('main')).toContainText('₹32,816');
}

test('advance approval matches the driver QR without another request', async ({ page }) => {
  await approveAhead(page, true);
  await openCreditSale(page);
  await inside(page, 'Use demo driver QR').click();
  await useApproval(page);
});

test('advance fuel code is single use and cannot be looked up by phone alone', async ({ page }) => {
  const code = await approveAhead(page, false);
  async function find() {
    await openCreditSale(page);
    await inside(page, 'No phone? Use code').click();
    await page.getByLabel('Customer phone number').fill('+12025550100');
    await expect(inside(page, 'Find approval')).toBeDisabled();
    await page.getByLabel('One-time fuel code').fill(code);
    await inside(page, 'Find approval').click();
  }
  await find();
  await useApproval(page);
  await find();
  await expect(page.getByRole('alert').filter({ hasText: 'No usable approval found' })).toBeVisible();
  await expect(inside(page, 'Use approval and start dispensing')).toHaveCount(0);
});

test('customer may cancel unused advance approval, returning reserved credit', async ({ page }) => {
  await approveAhead(page, true);
  await page
    .locator('main')
    .getByRole('button', { name: /AP 16 XY 9080/ })
    .click();
  page.once('dialog', (d) => d.accept());
  await inside(page, 'Cancel advance approval').click();
  await expect(page.locator('main')).toContainText('₹33,200');
  await openCreditSale(page);
  await inside(page, 'Use demo driver QR').click();
  await expect(inside(page, 'Request approval')).toBeVisible();
});

test('editable available credit, driver caps and a documented principal adjustment', async ({ page }) => {
  const main = page.locator('main');
  await button(page, 'Accounts').click();
  await main.getByRole('searchbox').fill('Kiran Logistics');
  await main.getByRole('button', { name: /Kiran Logistics/ }).click();
  await inside(page, 'Credit terms').click();
  await page.getByLabel('Available credit (₹)').fill('21200');
  await expect(page.getByLabel('Credit limit (₹)')).toHaveValue('38000.00');
  await inside(page, 'Save').click();
  await expect(main).toContainText('₹21,200');
  await inside(page, 'Adjust outstanding principal').click();
  await page.getByLabel('New principal (₹)').fill('16900');
  await expect(inside(page, 'Review adjustment')).toBeDisabled();
  await page.getByLabel('Reason (5–160 characters)').fill('Test balance correction');
  page.once('dialog', (d) => d.accept());
  await inside(page, 'Review adjustment').click();
  await expect(main).toContainText('₹21,100');
  await expect(main).toContainText('Test balance correction');
  await as(page, 'CUSTOMER');
  await expect(main).toContainText('Test balance correction');
  await expect(inside(page, 'Adjust outstanding principal')).toHaveCount(0);
  await inside(page, 'Edit limits').click();
  await page.getByLabel('Per fill limit').fill('250.75');
  await page.getByLabel('Daily limit').fill('');
  await inside(page, 'Save').click();
  await expect(main).toContainText('₹250.75');
  await expect(main).toContainText('No cap');
  await fits(page);
  await inside(page, 'Approve in advance').click();
  await page.getByLabel('Who will collect fuel?').selectOption({ label: 'Arjun Rao' });
  await page.getByLabel('Vehicle number').fill('AP 16 XY 9080');
  await page.getByLabel('Maximum amount (₹)').fill('251');
  await expect(inside(page, 'Approve one fill')).toBeDisabled();
});
