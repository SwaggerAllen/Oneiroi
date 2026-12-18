// Loopback-only development check. No target override in the dispatched suites.
import config from './playwright.config.js';
if (process.env.ORIGIN !== 'https://oneiroi.test' || process.env.GITHUB_ACTIONS) {
  throw new Error('The local configuration requires the test endpoint');
}
export default {
  ...config,
  use: {
    ...config.use,
    ignoreHTTPSErrors: true,
    launchOptions: {
      args: [
        '--no-proxy-server',
        '--host-resolver-rules=MAP oneiroi.test 127.0.0.1:18447, MAP * ~NOTFOUND',
      ],
    },
  },
};
