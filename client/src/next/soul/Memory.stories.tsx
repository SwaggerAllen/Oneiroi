import { turnLearning } from '../chat/evidenceData';
import { userEvent, within } from 'storybook/test';
import type { Meta, StoryObj } from '@storybook/react-vite';
import type { Message } from '../../api/types';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { fail, PENDING, type ApiMocks } from '../../stories/mockApi';
import { BookmarkPage, Memory } from './Memory';
import { bm, bookmarks, tags } from './storyData';

const meta = { title: 'Soul/Memory', component: Memory, args: { onBack: () => undefined } } satisfies Meta<typeof Memory>;
export default meta;
type Story = StoryObj<typeof meta>;

const index = { listed: [1, 2], private: [], left_out: 1, elsewhere: 0, description: 'One pin and one bookmark in front of every turn.' };
const reads: ApiMocks = {
  turnLearning,
  indexNow: index,
  bookmarks,
  bookmarksPage: { bookmarks, more: false },
  tags,
  retrieval: [{ target: 'bookmark/1', considered: 4, carried: 0, returned: 2, read: 1, used: 1, last_turn_ref: 't-2', last_read_at: null, last_returned_at: '2026-11-29T10:00:00Z', last_used_at: '2026-11-29T10:00:00Z' }],
};

export const Typical: Story = { parameters: env({ api: reads }) };

export const Use: Story = {
  parameters: env({ api: reads }),
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);
    await userEvent.click(await canvas.findByRole('button', { name: 'Use' }));
    await userEvent.click(await canvas.findByText('Latest turn evidence'));
  },
};

export const Empty: Story = {
  parameters: env({ api: { indexNow: { listed: [], private: [], left_out: 0, elsewhere: 0, description: 'Nothing yet.' }, bookmarks: [], bookmarksPage: { bookmarks: [], more: false }, tags: [], retrieval: [] } }),
};

export const Loading: Story = { parameters: env({ api: { indexNow: PENDING, bookmarks: PENDING, tags: PENDING, retrieval: PENDING } }) };

export const Failed: Story = { parameters: env({ api: { indexNow: fail(500), bookmarks: fail(500), tags: fail(500), retrieval: fail(404) } }) };

export const LongTextNarrow: Story = {
  parameters: env({ width: 'narrow', api: { ...reads, bookmarks: [bm({ number: 1, line: LONG, summary: LONG, tags: ['place', 'music'] }), bookmarks[1]] } }),
};

const span: Message[] = [
  { cursor: '1:0', session_key: 's1', turn_ref: 't0', role: 'user', content: 'Did you go to the lake?', sent_at: '2026-11-01T09:58:00Z', instant_inferred: false, actor: { kind: 'witness', id: 'a1', model: null }, refusal: false, domain: null, domain_tagged: false },
  { cursor: '2:0', session_key: 's1', turn_ref: 't1', role: 'assistant', content: 'The ice went out on a Tuesday.', sent_at: '2026-11-01T10:00:00Z', instant_inferred: false, actor: { kind: 'resident', id: 'r1', model: null }, refusal: false, domain: null, domain_tagged: false },
];

/** One bookmark, with the span of conversation it keeps. */
export const OneBookmark: StoryObj<typeof BookmarkPage> = {
  render: () => <BookmarkPage number={1} onBack={() => undefined} />,
  parameters: env({ api: { bookmarkDetail: { bookmark: bookmarks[0], span }, indexNow: index } }),
};

/** Made in a private session she hasn't shared: the line is withheld. */
export const PrivateBookmark: StoryObj<typeof BookmarkPage> = {
  render: () => <BookmarkPage number={3} onBack={() => undefined} />,
  parameters: env({ api: { bookmarkDetail: { bookmark: bookmarks[2], span: [] }, indexNow: index } }),
};

export const BookmarkLoading: StoryObj<typeof BookmarkPage> = {
  render: () => <BookmarkPage number={1} onBack={() => undefined} />,
  parameters: env({ api: { bookmarkDetail: PENDING, indexNow: index } }),
};
