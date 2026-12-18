import { defineConfig } from '@playwright/test';
const baseURL = process.env.ORIGIN!;
export default defineConfig({
  testDir: './journeys',
  workers: 1,
  retries: 0,
  forbidOnly: true,
  timeout: 60000,
  reporter: './reporter.ts',
  use: {
    baseURL,
    serviceWorkers: 'block',
    browserName: 'chromium',
    launchOptions: {
      args: [
        '--no-proxy-server',
        '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE ' + new URL(baseURL).hostname,
      ],
    },
  },
});
