import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { fail, PENDING, type ApiMocks } from '../../stories/mockApi';
import { annotations, docContext, filing, lease, read } from './storyData';
import { Viewer } from './Viewer';

const meta = {
  title: 'Records/Viewer',
  component: Viewer,
  args: { residentId: 'r1', slug: 'lily', path: 'notes/the-lake.md', onCite: () => undefined, onOpen: () => undefined, onBack: () => undefined, onGone: () => undefined },
} satisfies Meta<typeof Viewer>;
export default meta;
type Story = StoryObj<typeof meta>;

const around: ApiMocks = {
  citedBy: [{ from_path: 'essays/on-attention.md', target: 'lily:notes/the-lake.md', resolved: true, label: null }],
  documentReacts: [{ number: 1, emoji: '🌊', by: 'resident', reacted_at: '2026-11-29T10:00:00Z', path: 'notes/the-lake.md' }],
  reactVocabulary: [
    { emoji: '🌊', meaning: 'this moved me' },
    { emoji: '📌', meaning: 'keep this' },
  ],
  documentContext: docContext,
  memoryAnnotations: annotations(),
};

export const Typical: Story = { parameters: env({ api: { ...around, documentRead: read() } }) };

/** Someone holds the lease: the editor waits. */
export const Leased: Story = { parameters: env({ api: { ...around, documentRead: { ...read(), lease } } }) };

export const EmptyDocument: Story = { parameters: env({ api: { ...around, citedBy: [], documentReacts: [], documentRead: read('') } }) };

export const Loading: Story = { parameters: env({ api: { ...around, documentRead: PENDING } }) };

export const Failed: Story = { parameters: env({ api: { ...around, documentRead: fail(500, 'The record could not be read.') } }) };

export const LongTextNarrow: Story = {
  parameters: env({ width: 'narrow', api: { ...around, documentRead: read(`# ${LONG}\n\n${LONG}\n\n\`\`\`\n${LONG}\n\`\`\``, { title: LONG }) } }),
};

/** A record with an annotation beside its words (seshat#135). */
export const Annotated: Story = {
  parameters: env({ api: { ...around, documentRead: read(), memoryAnnotations: annotations('notes/the-lake.md', [filing({ number: 5, how: 'annotation' })]) } }),
};
