import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { FileEdit } from './FileEdit';
import { files } from './storyData';

const meta = { title: 'Soul/FileEdit', component: FileEdit, args: { file: 'SOUL.md', onDone: () => undefined } } satisfies Meta<typeof FileEdit>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = { parameters: env({ api: { files } }) };

/** A file not written yet starts empty. */
export const NotWrittenYet: Story = { args: { file: 'LINKS.md' }, parameters: env({ api: { files } }) };

export const Loading: Story = { parameters: env({ api: { files: PENDING } }) };

export const Failed: Story = { parameters: env({ api: { files: fail(500) } }) };

export const LongTextNarrow: Story = { parameters: env({ width: 'narrow', api: { files: [{ name: 'SOUL.md', content: `${LONG}\n\n${LONG}\n\n${LONG}` }] } }) };
