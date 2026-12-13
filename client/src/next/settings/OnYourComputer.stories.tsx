import type { Meta, StoryObj } from '@storybook/react-vite';
import { RequestFailed } from '../../api/client';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { codersApi, OnYourComputer, type Coders } from './OnYourComputer';
import { adapters } from './storyData';

// Her coder's roles come through `codersApi`, not `api` (the coders routes are typed by hand): a story names its read in
// `parameters.coders`, a record, 'pending' or 'refused'; saves and clears answer with the record changed.
const coders: Coders = { primary: 'claude-code', secondaries: ['codex'], fallback: true, cap: 4, set: false, attached: ['claude-code', 'codex'], limited: [], running: 0 };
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

type Read = Coders | 'pending' | 'refused';

const meta = {
  title: 'Settings/OnYourComputer',
  component: OnYourComputer,
  decorators: [
    (Story, ctx) => {
      const read = (ctx.parameters.coders ?? 'refused') as Read;
      let held: Coders | null = typeof read === 'string' ? null : read;
      codersApi.read = () =>
        read === 'pending' ? new Promise<never>(() => undefined) : held ? Promise.resolve(held) : Promise.reject(new RequestFailed(404, { kind: 'story', meaning: 'Not found.', request_id: 'story' }));
      codersApi.set = (_id, set) => Promise.resolve((held = { ...(held ?? coders), ...set, set: true }));
      codersApi.clearLimit = (_id, runtime) => Promise.resolve((held = { ...(held ?? coders), limited: (held ?? coders).limited.filter((l) => l.runtime !== runtime) }));
      return <Story />;
    },
  ],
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
export const CoderRolesDerived: Story = { parameters: { ...env({ api: { adapters: withCoders } }), coders } };
export const CoderRolesLimited: Story = { parameters: { ...env({ api: { adapters: withCoders } }), coders: limited } };
export const CoderRolesOneRuntime: Story = {
  parameters: { ...env({ api: { adapters: [...adapters, { adapter: 'coding-agent', role: 'brain', registered_at: '2026-12-01T10:00:00Z', revoked_at: null }] } }), coders: { ...coders, secondaries: [], attached: ['claude-code'] } },
};
export const CoderRolesLoading: Story = { parameters: { ...env({ api: { adapters: withCoders } }), coders: 'pending' } };
export const CoderRolesNarrow: Story = { parameters: { ...env({ api: { adapters: withCoders }, width: 'narrow' }), coders: limited } };
