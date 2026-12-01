import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { fail, PENDING, type ApiMocks } from '../../stories/mockApi';
import { SoulTab } from './SoulTab';
import { agreement, agreementOpen, agreementUnstated, files, soulRoot } from './storyData';

// The Soul tab's root: the agreement, who she is, and the rows below.
const meta = { title: 'Soul/SoulTab', component: SoulTab, args: { path: '' } } satisfies Meta<typeof SoulTab>;
export default meta;
type Story = StoryObj<typeof meta>;

const nothing: ApiMocks = Object.fromEntries(Object.keys(soulRoot).map((k) => [k, []]));

export const Typical: Story = { parameters: env({ api: soulRoot }) };

/** Her version 2 waits on him, and version 1's year is up. */
export const VersionWaiting: Story = { parameters: env({ api: { ...soulRoot, agreement: agreementOpen } }) };

/** A new resident: nothing agreed, no files written, nothing waiting. */
export const Empty: Story = {
  parameters: env({ api: { ...nothing, agreement: agreementUnstated, plugins: { plugins: [], proposals: [] }, predictions: { open: [], resolved: [], tally: {} } } }),
};

export const Loading: Story = { parameters: env({ api: {} }) };

export const Failed: Story = { parameters: env({ api: { ...soulRoot, agreement: fail(500), files: fail(500) } }) };

export const LongTextNarrow: Story = {
  parameters: env({
    width: 'narrow',
    api: { ...soulRoot, agreement: { ...agreement, contract: { ...agreement.contract, in_force: { ...agreement.versions[0], prose: `${LONG}\n\n${LONG}` } } }, files: files.map((f) => ({ ...f, content: LONG })) },
  }),
};

/** A page under the root, by its path. */
export const APage: Story = { args: { path: 'habits' }, parameters: env({ api: { habits: PENDING } }) };
