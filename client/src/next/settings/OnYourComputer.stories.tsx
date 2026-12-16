import type { Meta, StoryObj } from '@storybook/react-vite';
import type { Coders, CoderSettings, WorkLine } from '../../api/types';
import { env } from '../../stories/env';
import { fail, PENDING, type ApiMocks } from '../../stories/mockApi';
import { OnYourComputer } from './OnYourComputer';
import { adapters } from './storyData';

// Her coder's roles (sunna#218): a story names its read as `coders`; saves and clears answer with the record changed.
// Her coder's settings (sunna#222): the defaults, then a read with a change not read yet and two fallbacks reported.
const defaults: CoderSettings[] = [
  { runtime: 'claude-code', permissions: 'auto', primary_model: null, secondary_model: null, network: null, set_at: null, last_read: null, changed_since_read: false, fallbacks: [] },
  { runtime: 'codex', permissions: 'auto', primary_model: null, secondary_model: null, network: true, set_at: null, last_read: null, changed_since_read: false, fallbacks: [] },
];
const readAndFellBack: CoderSettings[] = [
  {
    ...defaults[0],
    permissions: 'auto',
    primary_model: 'opus',
    secondary_model: 'claude-sonnet-4-5',
    set_at: '2026-12-14T14:10:00Z',
    last_read: { by: 'launcher', at: '2026-12-14T14:02:00Z' },
    changed_since_read: true,
    fallbacks: [
      { id: 'f2', at: '2026-12-14T13:40:00Z', command: 'launcher', used: 'cache', reason: 'unreachable', mode: 'auto', reported_at: '2026-12-14T14:02:00Z' },
      { id: 'f1', at: '2026-12-13T09:12:00Z', command: 'delegate', used: 'defaults', reason: 'malformed', mode: 'auto', reported_at: '2026-12-13T10:00:00Z' },
    ],
  },
  { ...defaults[1], network: false, last_read: { by: 'delegate', at: '2026-12-14T11:30:00Z' } },
];
const coders: Coders = { primary: 'claude-code', secondaries: ['codex'], fallback: true, cap: 4, set: false, attached: ['claude-code', 'codex'], limited: [], running: 0, settings: defaults };
const work = { caps: { code: { cap: 4, count: 2, counted: ['120.8', '123.8'], waiting: [] }, docs: { cap: 4, count: 1, counted: ['126.5'], waiting: [] }, words: 'code: 2 of 4 (120.8, 123.8); docs: 1 of 4 (126.5)' } } as unknown as WorkLine;
const limited: Coders = {
  ...coders,
  set: true,
  running: 2,
  limited: [
    { runtime: 'codex', reset: '2026-12-13T20:00:00Z', since: '2026-12-13T09:00:00Z', delegation_id: '7d0c2a9e-1f53-4b8e-9a2c-3e4f5a6b7c8d' },
    { runtime: 'claude-code', reset: null, since: '2026-12-13T08:30:00Z', delegation_id: '1b2c3d4e-5f60-4718-8293-a4b5c6d7e8f9' },
  ],
};
const withCoders = [...adapters, { adapter: 'coder-claude-code', role: 'brain', registered_at: '2026-12-01T10:00:00Z', revoked_at: null }, { adapter: 'coder-codex', role: 'brain', registered_at: '2026-12-13T08:00:00Z', revoked_at: null }];

/** The roles read as `read`, a save or a clear changing what the next read answers. */
function roles(read: Coders): ApiMocks {
  let held = read;
  return {
    coders: () => held,
    setCoders: (_id, set) => (held = { ...held, ...set, set: true }),
    clearCoderLimit: (_id, runtime) => (held = { ...held, limited: held.limited.filter((l) => l.runtime !== runtime) }),
    setCoderSettings: (_id, runtime, set) =>
      (held = {
        ...held,
        settings: held.settings.map((x) =>
          x.runtime === runtime ? { ...x, ...set, network: x.network === null ? null : (set.network ?? true), set_at: new Date().toISOString(), changed_since_read: true } : x,
        ),
      }),
    work,
  };
}

const meta = {
  title: 'Settings/OnYourComputer',
  component: OnYourComputer,
} satisfies Meta<typeof OnYourComputer>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Registered: Story = { parameters: env({ api: { adapters } }) };
export const NoneYet: Story = { parameters: env({ api: { adapters: [] } }) };
export const Revoked: Story = { parameters: env({ api: { adapters: adapters.map((a) => ({ ...a, revoked_at: '2026-11-28T10:00:00Z' })) } }) };
export const Loading: Story = { parameters: env({ api: { adapters: PENDING } }) };
export const Failed: Story = { parameters: env({ api: { adapters: fail() } }) };
export const Narrow: Story = { parameters: env({ api: { adapters }, width: 'narrow' }) };

// Her coder (sunna#218): the roles derived from registration order, then set; a secondary limited; the old coding-agent adapter.
export const CoderRolesDerived: Story = { parameters: env({ api: { adapters: withCoders, ...roles(coders) } }) };
export const CoderRolesLimited: Story = { parameters: env({ api: { adapters: withCoders, ...roles(limited) } }) };
export const CoderRolesOneRuntime: Story = {
  parameters: env({ api: { adapters: [...adapters, { adapter: 'coding-agent', role: 'brain', registered_at: '2026-12-01T10:00:00Z', revoked_at: null }], ...roles({ ...coders, secondaries: [], attached: ['claude-code'] }) } }),
};
export const CoderRolesLoading: Story = { parameters: env({ api: { adapters: withCoders, coders: PENDING } }) };
export const CoderRolesNarrow: Story = { parameters: env({ api: { adapters: withCoders, ...roles(limited) }, width: 'narrow' }) };

// Her coder's settings (sunna#222): read, with a change not read yet and fallbacks reported; a save refused by name.
export const CoderSettingsRead: Story = { parameters: env({ api: { adapters: withCoders, ...roles({ ...coders, settings: readAndFellBack }) } }) };
export const CoderSettingsRefused: Story = {
  parameters: env({ api: { adapters: withCoders, ...roles(coders), setCoderSettings: fail(422, 'primary_model is a model name: letters, digits and . _ : / [ ] -.') } }),
};
export const CoderSettingsNarrow: Story = { parameters: env({ api: { adapters: withCoders, ...roles({ ...coders, settings: readAndFellBack }) }, width: 'narrow' }) };
