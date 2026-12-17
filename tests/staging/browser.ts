import { test as base, expect } from '@playwright/test';

export { expect };
export const test = base.extend<{ isolated: void }>({
  isolated: [
    async ({ page, context, baseURL }, use) => {
      const violations: string[] = [];
      await context.route('**/*', async (route) => {
        if (new URL(route.request().url()).origin === baseURL) return route.continue();
        violations.push('HTTP');
        await route.abort();
      });
      await context.routeWebSocket('**/*', async (ws) => {
        if (new URL(ws.url()).origin === baseURL!.replace('https:', 'wss:')) {
          ws.connectToServer();
        } else {
          violations.push('socket');
          await ws.close();
        }
      });
      try {
        await use();
      } finally {
        if ((await context.cookies(baseURL)).some((c) => c.name === '__Host-oneiroi')) {
          expect(new URL(page.url()).origin).toBe(baseURL);
          const status = await page.evaluate(
            async () => (await fetch('/v1/session', { method: 'DELETE', redirect: 'error' })).status,
          );
          expect(status).toBe(204);
        }
      }
      expect(violations).toEqual([]);
    },
    { auto: true },
  ],
});
