import { defineConfig } from '@playwright/test';

// Start the development build with NEXT_PUBLIC_DEMO_MODE=1 on loopback port 3180.
// Never run these payments or approval exercises against a connected station.
export default defineConfig({
  globalSetup: './e2e/preview.mjs',
  testDir: './e2e',
  timeout: 90000,
  expect: { timeout: 15000 },
  workers: 1,
  use: {
    baseURL: 'http://127.0.0.1:3194',
    channel: 'chrome',
    colorScheme: 'light',
    locale: 'en-IN',
    timezoneId: 'Asia/Kolkata',
    screenshot: 'only-on-failure',
    trace: 'retain-on-failure',
  },
  projects: [
    { name: 'desktop', use: { viewport: { width: 1440, height: 1014 } } },
    {
      name: 'phone',
      use: { viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true, deviceScaleFactor: 2 },
    },
  ],
});
