import { defineConfig } from '@playwright/test';

// Uses the local-only export built by scripts/verify_connected_web.py.
// Don't collect traces, screenshots, or videos containing credentials or QR codes.
export default defineConfig({
  globalSetup: './e2e/preview.mjs',
  testDir: './connected',
  workers: 1,
  timeout: 120_000,
  expect: { timeout: 15_000 },
  reporter: 'list',
  use: {
    baseURL: 'http://127.0.0.1:3194',
    channel: 'chrome',
    serviceWorkers: 'block',
    locale: 'en-IN',
    timezoneId: 'Asia/Kolkata',
    viewport: { width: 1440, height: 1014 },
    actionTimeout: 15_000,
    screenshot: 'off',
    trace: 'off',
    video: 'off',
  },
});
