import type { Meta, StoryObj } from '@storybook/react-vite';
import { fn } from 'storybook/test';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { Markdown } from './Markdown';

// Her words rendered: markdown, no raw HTML, her citations as chips.
const meta = {
  title: 'Chat/Markdown',
  component: Markdown,
  args: { onCite: fn(), text: 'A plain line, with **bold**, _italic_ and a [link](https://example.com).' },
} satisfies Meta<typeof Markdown>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Plain: Story = {};
export const WithCitations: Story = { args: { text: 'I wrote it up in lily:journal/2026-11-29, and bookmarked it as lily:bookmark/12.' } };
export const Rich: Story = {
  args: { text: '## A heading\n\n- one\n- two\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n> a quote\n\n`inline code`\n\n<b>raw html stays text</b>' },
};
export const HardBreaks: Story = { args: { text: 'line one\nline two\nline three', breaks: true } };
export const LongText: Story = { args: { text: LONG }, parameters: env({ width: 'narrow' }) };
