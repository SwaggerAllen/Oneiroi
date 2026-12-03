import { api, RequestFailed } from '../api/client';

// Stories never reach a server (.storybook/README.md): every method on
// `api` is swapped for a stand-in before the story renders. A story names
// the answers it needs in `parameters.api`; anything it does not name
// stays pending, so an unnamed read draws its loading state.

type Api = typeof api;
type Answer<K extends keyof Api> = Awaited<ReturnType<Api[K]>>;

/** One method's stand-in: the answer itself, or a function of the call's arguments. */
export type Mock<K extends keyof Api> = Answer<K> | ((...args: Parameters<Api[K]>) => Answer<K> | Promise<Answer<K>>);

export type ApiMocks = { [K in keyof Api]?: Mock<K> | typeof PENDING | Failure };

/** Never settles: the loading state. */
export const PENDING = Symbol('pending');

/** A refusal, as the server sends one. */
export interface Failure {
  readonly fail: { status: number; meaning: string };
}

export const fail = (status = 500, meaning = 'The server could not answer.'): Failure => ({ fail: { status, meaning } });

const isFailure = (m: unknown): m is Failure => typeof m === 'object' && m !== null && 'fail' in m && Object.keys(m).length === 1;

const pending = () => new Promise<never>(() => undefined);

const originals = { ...api } as Record<string, unknown>;

/** Not calls but links built from their arguments: kept as they are. */
const LINKS = new Set(['downloadUrl']);

/** Swaps every method on `api` for the story's stand-ins; unnamed ones never settle. */
export function installApi(mocks: ApiMocks = {}): void {
  const target = api as unknown as Record<string, unknown>;
  for (const key of Object.keys(originals)) {
    if (typeof originals[key] !== 'function' || LINKS.has(key)) continue;
    const mock = (mocks as Record<string, unknown>)[key];
    target[key] = (...args: unknown[]) => {
      if (mock === undefined || mock === PENDING) return pending();
      if (isFailure(mock)) {
        return Promise.reject(new RequestFailed(mock.fail.status, { kind: 'story', meaning: mock.fail.meaning, request_id: 'story' }));
      }
      if (typeof mock === 'function') return Promise.resolve((mock as (...a: unknown[]) => unknown)(...args));
      return Promise.resolve(structuredClone(mock));
    };
  }
}
