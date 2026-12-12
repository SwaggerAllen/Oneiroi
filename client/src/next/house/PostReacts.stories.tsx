import type { Meta, StoryObj } from '@storybook/react-vite';
import { env, HOUSE } from '../../stories/env';
import { PostReacts } from './PostReacts';

// The reacts under a house thread's post (seshat#160): glyph and senders, no gloss.
const reacts = [
  { number: 1, post: 2, glyph: '🌿', by: 'Andrew', by_id: 'a1', at: '2026-11-30T10:00:00Z' },
  { number: 2, post: 2, glyph: '🌿', by: 'Scarlett', by_id: 'r2', at: '2026-11-30T10:05:00Z' },
  { number: 3, post: 2, glyph: '🦉', by: 'Scarlett', by_id: 'r2', at: '2026-11-30T10:06:00Z' },
];
const meta = {
  title: 'House/PostReacts',
  component: PostReacts,
  args: { thread: 'threads/herons', post: 2, reacts, canReact: true },
  parameters: env({ subject: HOUSE, api: { householdReactsRecent: { glyphs: ['🌿', '🔥'] } } }),
} satisfies Meta<typeof PostReacts>;
export default meta;
type Story = StoryObj<typeof meta>;

export const OnAnothers: Story = {};
export const OnYours: Story = { args: { canReact: false } };
export const NoneYet: Story = { args: { reacts: [] } };
