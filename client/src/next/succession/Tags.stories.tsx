import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail } from '../../stories/mockApi';
import { TagNames, TagsSection, TagToggles } from './Tags';
import { at, reads, tags, tagSet } from './storyData';

// Tags, not scales (janus#68): the board on the Questions page, a
// judge's toggles on an answer, and the slugs beside a judgment.
const meta: Meta<typeof TagsSection> = {
  title: 'Succession/Tags',
  component: TagsSection,
  args: { s: at('forked'), tags },
  parameters: env({ api: reads(at('forked')) }),
};
export default meta;
type Story = StoryObj<typeof meta>;

export const Board: Story = {};
export const BoardEmpty: Story = { args: { tags: [] } };
export const BoardClosed: Story = { args: { s: at('screening') } };

export const Toggles: Story = {
  render: () => <TagToggles question={1} answer="A" on={[tagSet[0].tag_id]} tagSet={tagSet} locked={false} label="Tags on answer A" />,
};
export const TogglesLocked: Story = { render: () => <TagToggles question={1} answer="baseline" on={[]} tagSet={tagSet} locked label="Tags on the baseline" /> };
export const TogglesRefused: Story = {
  parameters: env({ api: { tagAnswer: fail(409, 'Results are ready: tags are locked.') } }),
  render: () => <TagToggles question={1} answer="A" on={[]} tagSet={tagSet} locked={false} label="Tags on answer A" />,
};
export const Names: Story = { render: () => <TagNames ids={tagSet.map((t) => t.tag_id)} tagSet={tagSet} /> };
