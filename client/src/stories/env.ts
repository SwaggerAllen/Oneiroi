import type { Subject } from '../next/state/resident';
import type { useShell } from '../next/state/store';
import type { ApiMocks } from './mockApi';

export const WIDTHS = { phone: 390, narrow: 320, wide: 1180, full: undefined } as const;

export interface StoryEnv {
  /** The answers `api` gives in this story; unnamed methods stay pending. */
  api?: ApiMocks;
  /** Device state over the store's first state. */
  shell?: Partial<ReturnType<(typeof useShell)['getState']>>;
  subject?: Subject;
  width?: keyof typeof WIDTHS;
  /** The address the story starts at (`#/r/lily/records/doc/x.md`), for screens that read it (client#30). */
  hash?: string;
  /** Tabs' stacks remembered before the story, keyed `<base>|<tab>` (`/r/lily|records`), for screens that read them. */
  stacks?: Record<string, string[]>;
}

export const LILY: Subject = { id: 'r1', slug: 'lily', name: 'Lily' };
export const HOUSE: Subject = { id: 'house', slug: 'house', name: 'The house', kind: 'house' };

/** A story's parameters, typed: `parameters: env({ api: { … }, width: 'narrow' })`. */
export const env = (e: StoryEnv) => ({ env: e });
