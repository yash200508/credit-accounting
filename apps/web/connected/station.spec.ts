import { test, expect, type Browser, type Locator, type Page } from '@playwright/test';

// These are the fake phone suffixes provisioned in the disposable Supabase
// stack, not a role switch. Each identity gets its own browser storage.
const identities = { Owner: 1, Manager: 3, Attendant: 4, Customer: 5, Driver: 6, Unlinked: 7 };
type User = keyof typeof identities;
const phone = (user: User) => '+1202555010' + identities[user];
const button = (root: Page | Locator, name: string) => root.getByRole('button', { name, exact: true });
const inside = (page: Page, name: string) => button(page.locator('main'), name);
const origin = 'http://127.0.0.1:3194';
const api = 'http://127.0.0.1:54321';

test.afterEach(async ({ browser }) => {
  await Promise.all(browser.contexts().map((context) => context.close()));
});

async function openLogin(browser: Browser, mobile = false) {
  if (process.env.RUNNER_ENVIRONMENT !== 'github-hosted' || !process.env.BUNK_FIXTURE_PASSWORDS)
    throw Error('Requires the disposable connected CI fixtures');
  const page = await browser.newPage({
    viewport: mobile ? { width: 390, height: 844 } : { width: 1440, height: 1014 },
    isMobile: mobile,
    hasTouch: mobile,
    serviceWorkers: 'block',
  });
  // Do not let a misconfigured build reach a hosted project or messaging service.
  await page
    .context()
    .route('**/*', (route) =>
      [origin, api].includes(new URL(route.request().url()).origin) ? route.continue() : route.abort(),
    );
  await page.goto(origin);
  await expect(button(page, 'Sign in')).toBeVisible();
  return page;
}

async function signIn(page: Page, user: User) {
  const passwords = JSON.parse(process.env.BUNK_FIXTURE_PASSWORDS!);
  await page.getByLabel('Phone number', { exact: true }).fill(phone(user));
  await page.getByLabel('Password', { exact: true }).fill(passwords[identities[user]]);
  await button(page, 'Sign in').click();
}

async function menu(page: Page) {
  await page
    .locator('header button.mobile:visible, header .profile button[aria-expanded]:visible')
    .first()
    .click();
  await expect(page.locator('aside')).toBeVisible();
  return page.locator('aside');
}

async function checkRole(page: Page, role: Exclude<User, 'Unlinked'>) {
  const panel = await menu(page);
  await expect(panel).toContainText(role + ' · Fixture A North');
  await expect(page.locator('select.demo')).toHaveCount(0);
  await expect(button(panel, 'Team & access')).toHaveCount(['Owner', 'Manager'].includes(role) ? 1 : 0);
  await expect(button(panel, 'Collect via QR')).toHaveCount(['Customer', 'Driver'].includes(role) ? 0 : 1);
  await panel.locator('button.icon').click();
  await expect(panel).toHaveCount(0);
}

async function denied(page: Page) {
  // Next.js also mounts an empty role=alert for route announcements.
  await expect(page.getByRole('alert').filter({ hasText: 'No active station access' })).toBeVisible();
  await expect(button(page, 'Check access')).toBeVisible();
  await expect(button(page, 'Sign out')).toBeVisible();
  await expect(page.locator('main, aside, select.demo')).toHaveCount(0);
}

async function signOut(page: Page) {
  const logout = page.waitForResponse(
    (r) => r.url().startsWith(api + '/auth/v1/logout') && r.request().method() === 'POST',
  );
  await button(await menu(page), 'Sign out').click();
  expect((await logout).ok()).toBe(true);
  await expect(button(page, 'Sign in')).toBeVisible();
  await page.reload();
  await expect(button(page, 'Sign in')).toBeVisible();
  await expect(page.locator('main, aside')).toHaveCount(0);
}

test('owner links a verified phone, suspends a manager session, and restores it', async ({ browser }) => {
  const owner = await openLogin(browser);
  await signIn(owner, 'Owner');
  await checkRole(owner, 'Owner');
  const manager = await openLogin(browser);
  await signIn(manager, 'Manager');
  await checkRole(manager, 'Manager');
  await button(await menu(manager), 'Team & access').click();
  await expect(inside(manager, 'Link verified phone')).toBeVisible();
  await expect(inside(manager, 'Pause access')).toHaveCount(0);

  const recruit = await openLogin(browser, true);
  await signIn(recruit, 'Unlinked');
  await denied(recruit);
  await button(await menu(owner), 'Team & access').click();
  await inside(owner, 'Link verified phone').click();
  await owner.getByRole('combobox', { name: 'Role' }).selectOption('ATTENDANT');
  await owner.getByLabel('Full name').fill('Fixture New Attendant');
  await owner.getByLabel('Phone number').fill(phone('Unlinked'));
  owner.once('dialog', (dialog) => dialog.accept());
  await inside(owner, 'Save').click();
  await expect(inside(owner, 'Link verified phone')).toBeVisible();
  await button(recruit, 'Check access').click();
  await checkRole(recruit, 'Attendant');
  await signOut(recruit);

  await owner.getByLabel('Find a member').fill('Fixture Manager A');
  const row = owner.getByRole('listitem').filter({ hasText: 'Fixture Manager A' });
  for (const action of ['Pause access', 'Restore access']) {
    await button(row, action).click();
    await button(owner.getByRole('dialog'), action).click();
    await expect(button(row, action === 'Pause access' ? 'Restore access' : 'Pause access')).toBeVisible();
    if (action === 'Pause access') {
      await manager.reload();
      await denied(manager);
    } else {
      await button(manager, 'Check access').click();
      await checkRole(manager, 'Manager');
    }
  }
  await signOut(owner);
  // Reuse the signed-out owner's browser with the second supported login method.
  await button(owner, 'Email').click();
  await owner.getByLabel('Email address').fill('driver-a@example.test');
  await owner
    .getByLabel('Password', { exact: true })
    .fill(JSON.parse(process.env.BUNK_FIXTURE_PASSWORDS!)[identities.Driver]);
  await button(owner, 'Sign in').click();
  await checkRole(owner, 'Driver');
  await expect(owner.locator('main')).not.toContainText('Available credit');
});

test('connected credit request, partial fill, repayment and verified shift persist across roles', async ({
  browser,
}) => {
  // The preceding HTTP simulation left P1 closed at 29.717 L, at ₹106/L,
  // and the customer with ₹25,000 available and no debt.
  const attendant = await openLogin(browser);
  await signIn(attendant, 'Attendant');
  await checkRole(attendant, 'Attendant');
  await inside(attendant, 'Open shift').click();
  await inside(attendant, 'Check in').click();
  await expect(inside(attendant, 'Check out')).toBeVisible();
  await inside(attendant, 'Start shift').click();
  await attendant.getByLabel('Nozzle').selectOption('P1');
  await attendant.getByLabel('Opening meter (L)').fill('29.717');
  await attendant.getByLabel('Opening cash (₹)').fill('0');
  await inside(attendant, 'Save').click();
  await expect(inside(attendant, 'Submit handover')).toBeVisible();
  await attendant.reload();
  await expect(inside(attendant, 'Shift handover')).toBeVisible();

  const driver = await openLogin(browser, true);
  await signIn(driver, 'Driver');
  await checkRole(driver, 'Driver');
  await inside(driver, 'Show driver QR').click();
  // Pass only the issued QR payload through the scanner input. The camera
  // decoder has separate coverage in the simulated-camera browser suite.
  const issuance = driver.waitForResponse(
    (r) =>
      r.url() === api + '/rest/v1/rpc/bunk' &&
      r.request().method() === 'POST' &&
      r.request().postDataJSON().action === 'issue_qr',
  );
  await inside(driver, 'Issue new QR').click();
  const { token } = await (await issuance).json();
  if (!token) throw Error('The server did not issue a QR');
  await expect(inside(driver, 'Replace code')).toBeVisible();
  const scan = async () => {
    await expect(inside(attendant, 'Use demo driver QR')).toHaveCount(0);
    await attendant.getByLabel('QR code from scanner').fill(token);
    await inside(attendant, 'Look up account').click();
  };
  await inside(attendant, 'New sale').click();
  await attendant.getByLabel('Payment method').selectOption('CREDIT');
  await scan();
  await inside(attendant, '₹500').click();
  const plate = attendant.getByLabel('Vehicle number');
  await plate.fill('X');
  await expect(inside(attendant, 'Request approval')).toBeDisabled();
  await plate.fill('AP 16 AB 9876');
  await inside(attendant, 'Request approval').click();
  await expect(attendant.locator('main')).toContainText('Awaiting approval');
  await expect(inside(attendant, 'Approve ₹500')).toHaveCount(0);

  const customer = await openLogin(browser, true);
  await signIn(customer, 'Customer');
  await checkRole(customer, 'Customer');
  await customer.getByRole('button', { name: /Review fuel request.*AP 16 AB 9876/ }).click();
  await inside(customer, 'Approve ₹500').click();
  await expect(customer.locator('main')).toContainText('₹24,500');
  await inside(attendant, 'Refresh').click();
  await inside(attendant, 'Start dispensing').click();
  await inside(attendant, '4').click();
  attendant.once('dialog', (dialog) => dialog.accept());
  await inside(attendant, 'Create bill for ₹424').click();
  await expect(attendant.getByRole('heading', { name: 'Fuel receipt' })).toBeVisible();
  await expect(attendant.locator('main')).toContainText('₹76');
  await customer.reload();
  await expect(customer.locator('main')).toContainText('₹24,576');
  await driver.reload();
  await expect(driver.getByRole('button', { name: /AP 16 AB 9876.*Billed/ })).toBeVisible();
  await expect(driver.locator('main')).not.toContainText('Available credit');

  await inside(attendant, 'Done').click();
  await inside(attendant, 'Collect payment').click();
  await scan();
  const principal = attendant.getByLabel('Principal paid (₹)');
  await principal.fill('425');
  await expect(inside(attendant, 'Save')).toBeDisabled();
  await expect(attendant.locator('main').getByRole('alert')).toContainText('outstanding balance of ₹424');
  await principal.fill('100');
  attendant.once('dialog', (dialog) => dialog.accept());
  await inside(attendant, 'Save').click();
  await expect(attendant.getByRole('heading', { name: 'Payment receipt' })).toBeVisible();
  await customer.reload();
  await expect(customer.locator('main')).toContainText('₹24,676');
  await expect(customer.locator('main')).toContainText('₹324 principal');

  await inside(attendant, 'Done').click();
  await inside(attendant, 'Shift handover').click();
  await inside(attendant, 'Submit handover').click();
  await attendant.getByLabel('Closing meter (L)').fill('33.717');
  await attendant.getByLabel('Counted cash (₹)').fill('100');
  attendant.once('dialog', (dialog) => dialog.accept());
  await inside(attendant, 'Save').click();
  await expect(attendant.locator('main')).toContainText('Cash and meter match');
  await inside(attendant, 'Check out').click();
  await expect(inside(attendant, 'Check in')).toBeVisible();
  const manager = await openLogin(browser);
  await signIn(manager, 'Manager');
  await button(await menu(manager), 'Shifts').click();
  manager.once('dialog', (dialog) => dialog.accept());
  await inside(manager, 'Verify & close').click();
  await expect(inside(manager, 'Verify & close')).toHaveCount(0);
  await manager.reload();
  await button(manager, 'Sales').click();
  const sale = manager.getByRole('row').filter({ hasText: 'AP 16 AB 9876' });
  await expect(sale).toHaveCount(1);
  await expect(sale).toContainText('₹424');
});

test('customer preapproves a driver and staff use the saved code once without a phone', async ({
  browser,
}) => {
  const customer = await openLogin(browser, true);
  const firstRead = customer.waitForResponse(
    (r) =>
      r.url() === api + '/rest/v1/rpc/bunk' &&
      r.request().method() === 'POST' &&
      r.request().postDataJSON().action === 'state',
  );
  await signIn(customer, 'Customer');
  await checkRole(customer, 'Customer');
  const initial = await (await firstRead).json();
  const account = initial.customers[0];
  const product = initial.products.find((p: { nozzle: string }) => p.nozzle === 'P1');
  const driver = initial.drivers.find(
    (d: { active: boolean; customerId: string }) => d.active && d.customerId === account.id,
  );
  expect(product.rate).toBe(10600);
  expect(account.available).toBeGreaterThanOrEqual(50000);
  await inside(customer, 'Approve in advance').click();
  await customer.getByLabel('Who will collect fuel?').selectOption(driver.id);
  await customer.getByLabel('Fuel and nozzle').selectOption(product.id);
  await customer.getByLabel('Vehicle number').fill('AP 16 ZX 6590');
  await customer.getByLabel('Maximum amount (₹)').fill('500');
  customer.once('dialog', (d) => d.accept());
  await inside(customer, 'Approve one fill').click();
  const code = (await customer.locator('.fuel-code').innerText()).replaceAll(' ', '');
  if (!/^[0-9A-F]{16}$/.test(code)) throw Error('Missing one-time fuel code');
  await inside(customer, 'Done').click();
  await expect(customer.locator('.fuel-code')).toHaveCount(0);

  // The previous shift is closed. A manager can post a direct station sale.
  const manager = await openLogin(browser);
  await signIn(manager, 'Manager');
  await checkRole(manager, 'Manager');
  async function lookup() {
    await button(manager, 'Sales').click();
    await inside(manager, 'New sale').click();
    await manager.getByLabel('Payment method').selectOption('CREDIT');
    await inside(manager, 'No phone? Use code').click();
    await manager.getByLabel('Customer phone number').fill(account.phone);
    await expect(inside(manager, 'Find approval')).toBeDisabled();
    await manager.getByLabel('One-time fuel code').fill(code);
    await inside(manager, 'Find approval').click();
  }
  await lookup();
  const start = inside(manager, 'Use approval and start dispensing');
  await expect(start).toBeDisabled();
  await expect(inside(manager, 'Request approval')).toHaveCount(0);
  await manager.getByLabel('Confirm vehicle number').fill('AP 16 ZX 6590');
  await start.click();
  await inside(manager, '1').click();
  manager.once('dialog', (d) => d.accept());
  await inside(manager, 'Create bill for ₹106').click();
  await expect(manager.getByRole('heading', { name: 'Fuel receipt' })).toBeVisible();
  await expect(manager.locator('main')).toContainText('₹394');
  await inside(manager, 'Done').click();
  await lookup();
  await expect(manager.getByRole('alert').filter({ hasText: 'No usable approval found' })).toBeVisible();
  await expect(start).toHaveCount(0);

  const finalRead = customer.waitForResponse(
    (r) =>
      r.url() === api + '/rest/v1/rpc/bunk' &&
      r.request().method() === 'POST' &&
      r.request().postDataJSON().action === 'state',
  );
  await customer.reload();
  const after = await (await finalRead).json();
  expect(after.customers[0].available).toBe(account.available - 10600);
  expect(after.customers[0].principal).toBe(account.principal + 10600);
  expect(after.bills.filter((b: { vehicle: string }) => b.vehicle === 'AP 16 ZX 6590')).toHaveLength(1);
  await signOut(manager);
  await signOut(customer);
});

test('new customer verifies an unused number and waits for a matching station account', async ({
  browser,
}) => {
  const number = process.env.BUNK_REGISTER_PHONE,
    otp = process.env.BUNK_REGISTER_OTP;
  if (number !== '+12025550188' || !otp || !process.env.BUNK_FIXTURE_REPLACEMENT)
    throw Error('Missing local fixture');
  const customer = await openLogin(browser, true);
  await button(customer, 'Register mobile number').click();
  await customer.getByLabel('Phone number').fill(number);
  await button(customer, 'Send verification code').click();
  await customer.getByLabel('Verification code').fill(otp);
  await button(customer, 'Continue').click();
  await customer.getByLabel('Password', { exact: true }).fill(process.env.BUNK_FIXTURE_REPLACEMENT);
  await button(customer, 'Continue').click();
  await denied(customer);
  const owner = await openLogin(browser);
  await signIn(owner, 'Owner');
  await button(owner, 'Accounts').click();
  await inside(owner, 'Add customer').click();
  await owner.getByLabel('Full name').fill('Fixture Register Transport');
  await owner.getByLabel('Phone number').fill(number);
  await owner.getByLabel('Credit limit (₹)').fill('30000');
  await inside(owner, 'Save').click();
  await expect(inside(owner, 'Link verified customer')).toBeVisible();
  await button(customer, 'Check access').click();
  await denied(customer);
  owner.once('dialog', (d) => d.accept());
  await inside(owner, 'Link verified customer').click();
  await expect(inside(owner, 'Link verified customer')).toHaveCount(0);
  await button(customer, 'Check access').click();
  await checkRole(customer, 'Customer');
  await signOut(customer);
  await signOut(owner);
});

test('simulated recovery sets a new password and keeps the customer role', async ({ browser }) => {
  const customer = await openLogin(browser, true);
  const {
    BUNK_FIXTURE_PHONE: number,
    BUNK_FIXTURE_OTP: code,
    BUNK_FIXTURE_REPLACEMENT: replacement,
  } = process.env;
  if (!number || number !== phone('Customer') || !code || !replacement)
    throw Error('The disposable customer verification fixture is required');
  await button(customer, 'Forgot password?').click();
  await customer.getByLabel('Phone number').fill(number);
  await button(customer, 'Send verification code').click();
  await customer.getByLabel('Verification code').fill(code);
  await button(customer, 'Continue').click();
  const password = customer.getByLabel('Password', { exact: true });
  await password.fill('weak');
  await expect(button(customer, 'Continue')).toBeDisabled();
  await expect(customer.locator('main')).toHaveCount(0);
  await password.fill(replacement);
  await button(customer, 'Continue').click();
  await checkRole(customer, 'Customer');
  await signOut(customer);
  await signIn(customer, 'Customer');
  await expect(customer.locator('form').getByRole('alert')).toContainText('Check your sign-in details');
  await password.fill(replacement);
  await button(customer, 'Sign in').click();
  await checkRole(customer, 'Customer');
});

test('manager hands a three-account draft to the owner for a single customer-only transfer', async ({
  browser,
}) => {
  const manager = await openLogin(browser, true);
  await signIn(manager, 'Manager');
  await checkRole(manager, 'Manager');
  await button(manager, 'Accounts').first().click();
  await inside(manager, 'Import old customer accounts').click();
  await expect(manager.getByRole('region', { name: 'Google Forms inbox' })).toHaveCount(0);
  await inside(manager, 'Excel / CSV').click();
  const [sheet] = await Promise.all([manager.waitForEvent('download'), inside(manager, 'Excel').click()]);
  await manager.getByLabel('Choose Excel or CSV').setInputFiles({
    name: sheet.suggestedFilename(),
    mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    buffer: await (await import('node:fs/promises')).readFile(await sheet.path()),
  });
  await expect(manager.getByLabel('Select a customer')).toBeVisible();
  await inside(manager, 'Review opening balances').click();
  await expect(manager.getByText('Matched', { exact: true })).toHaveCount(3);
  await manager.getByRole('checkbox').check();
  await inside(manager, 'Check with station').click();
  await expect(manager.locator('main')).toContainText('Owner approval required');
  await expect(manager.getByLabel(/Type the station name/)).toHaveCount(0);
  const [file] = await Promise.all([manager.waitForEvent('download'), inside(manager, 'Save draft').click()]);
  const owner = await openLogin(browser);
  await signIn(owner, 'Owner');
  await checkRole(owner, 'Owner');
  await button(await menu(owner), 'Paper books').click();
  await owner.getByLabel('Open saved draft').setInputFiles(await file.path());
  await expect(owner.getByLabel('Select a customer')).toBeVisible();
  await inside(owner, 'Review opening balances').click();
  await expect(owner.locator('main')).toContainText('₹12,595');
  await owner.getByRole('checkbox').check();
  await inside(owner, 'Check with station').click();
  const name = owner.getByLabel(/Type the station name/);
  await expect(name).toBeVisible();
  await expect(inside(owner, 'Import customer accounts')).toBeDisabled();
  await name.fill('Fixture A North');
  owner.once('dialog', (dialog) => dialog.accept());
  const [posted] = await Promise.all([
    owner.waitForResponse(
      (r) =>
        r.url() === api + '/rest/v1/rpc/bunk' &&
        r.request().method() === 'POST' &&
        r.request().postDataJSON()?.action === 'credit_book_commit',
    ),
    inside(owner, 'Import customer accounts').click(),
  ]);
  if (!posted.ok()) {
    const cause = await posted.json().catch(() => ({}));
    throw Error(
      'Customer book import failed ' +
        posted.status() +
        ' ' +
        cause.code +
        ' ' +
        String(cause.message).slice(0, 200),
    );
  }
  await expect(owner.getByRole('heading', { name: 'Customer accounts imported' })).toBeVisible();
  await inside(owner, 'View accounts').click();
  const account = owner.getByRole('button').filter({ hasText: 'Sample Haulage' });
  await expect(account).toContainText('₹1,520');
  await expect(account).toContainText('Sample Road 3');
  await account.click();
  await inside(owner, 'Statement').click();
  await inside(owner, 'Paper register').click();
  const panel = owner.getByRole('region', { name: 'Statements' });
  await expect(panel).toContainText('Balance at transfer');
  await expect(panel).toContainText('₹1,520');
  await expect(panel).toContainText(/waiv/i);
});

test('Google Forms waits for complete history and fresh owner approval', async ({ browser }) => {
  const owner = await openLogin(browser, true);
  await signIn(owner, 'Owner');
  await checkRole(owner, 'Owner');
  await button(await menu(owner), 'Paper books').click();
  const inbox = owner.getByRole('region', { name: 'Google Forms inbox' });
  await button(inbox, 'Connect Google Sheets').click();
  const sourceId = 'Fixture_Responses_Sheet';
  await inbox
    .getByLabel('Response spreadsheet link')
    .fill('https://docs.google.com/spreadsheets/d/' + sourceId + '/edit');
  const [linked] = await Promise.all([
    owner.waitForResponse(
      (r) =>
        r.url() === api + '/rest/v1/rpc/sheet_inbox' &&
        r.request().method() === 'POST' &&
        r.request().postDataJSON().p_action === 'connect',
    ),
    button(inbox, 'Create setup code').click(),
  ]);
  expect(linked.ok()).toBe(true);
  const token = (await linked.json()).token;
  const apikey = await linked.request().headerValue('apikey');
  if (!apikey || !token) throw Error('Missing local connection');
  const send = async (rows: { row: number; cells: string[] }[]) => {
    const r = await owner.request.post(api + '/rest/v1/rpc/sheet_receive', {
      maxRedirects: 0,
      headers: { apikey },
      data: { p_sheet: sourceId, p_token: token, p_rows: rows },
    });
    expect(r.ok()).toBe(true);
    await button(inbox, 'Refresh inbox').click();
  };
  const who = ['Sample Sheet Account', '', 'Synthetic address'];
  const now = new Intl.DateTimeFormat('sv-SE', { timeZone: 'Asia/Kolkata' }).format(new Date());
  const past = (n: number) => new Date(Date.parse(now) - n * 86400000).toISOString().slice(0, 10);
  const purchase = {
    row: 3,
    cells: [...who, ...Array(12).fill(''), past(10), 'CREDIT', '10000', '', 'UI-1'],
  };
  await send([
    {
      row: 2,
      cells: [
        ...who,
        'Fixture page',
        '25000',
        '30',
        '0',
        '18.25',
        'calculate',
        '8000',
        '45',
        'full',
        ...Array(8).fill(''),
      ],
    },
  ]);
  await expect(inbox).toContainText('Waiting for this customer');
  await expect(button(inbox, 'Review customer')).toHaveCount(0);
  await send([purchase]);
  await expect(inbox).toContainText('2 pending');
  await button(inbox, 'Review customer').click();
  await expect(owner.locator('.credit-report')).toContainText('Check balance or limit');
  const payment = { row: 4, cells: [...who, ...Array(12).fill(''), past(5), 'PAYMENT', '2000', '', 'UI-2'] };
  await send([payment]);
  await expect(owner.locator('.credit-report')).toContainText('Responses changed');
  await send([payment]);
  await expect(inbox).toContainText('3 pending');
  await button(inbox, 'Review customer').click();
  await expect(owner.locator('.credit-report')).toContainText('₹8,000 + ₹45');
  await owner.getByRole('checkbox').check();
  await inside(owner, 'Check with station').click();
  await owner.getByLabel(/Type the station name/).fill('Fixture A North');
  owner.once('dialog', (dialog) => dialog.accept());
  await inside(owner, 'Import customer accounts').click();
  await expect(owner.getByRole('heading', { name: 'Customer accounts imported' })).toBeVisible();
  await inside(owner, 'Return to Google Forms inbox').click();
  await expect(inbox).toContainText('0 pending');
  await send([purchase, payment]);
  await expect(inbox).toContainText('0 pending');
  await button(inbox, 'Sync settings').click();
  owner.once('dialog', (dialog) => dialog.accept());
  await button(inbox, 'Disconnect').click();
  await expect(button(inbox, 'Connect Google Sheets')).toBeVisible();
  await signOut(owner);
});
