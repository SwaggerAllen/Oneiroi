import type { Reporter, TestCase, TestResult } from '@playwright/test/reporter';

// Never forward Playwright error messages, HTML, screenshots or network data.
export default class Summary implements Reporter {
  onTestEnd(test: TestCase, result: TestResult) {
    const id = test.title.match(/^J0[126789]\b/)?.[0];
    const timing = Object.fromEntries(
      result.annotations
        .filter(
          (a) =>
            ['small_ms', 'aged_ms', 'small_response_ms', 'aged_response_ms'].includes(a.type) &&
            /^\d+$/.test(a.description ?? ''),
        )
        .map((a) => [a.type, Number(a.description)]),
    );
    console.log(JSON.stringify({ id, status: result.status, duration: result.duration, timing }));
  }
}
