import type { Meta, StoryObj } from '@storybook/react-vite';
import { fn } from 'storybook/test';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { Peek } from './Peek';
import { bookmark, chatApi, messages } from './storyData';

// A citation opened where it was cited: a sheet on a phone.
const doc = { content: `# 29 November\n\nThe backfill closed at four. ${LONG}` };
const detail = { bookmark: bookmark(12), span: messages };

const meta = {
  title: 'Chat/Peek',
  component: Peek,
  args: { residentId: 'r1', citation: { slug: 'lily', kind: 'journal', ref: '2026-11-29' }, onClose: fn(), onOpenFully: fn(), onCite: fn() },
  parameters: env({ api: chatApi({ document: doc, bookmarkDetail: detail }) }),
} satisfies Meta<typeof Peek>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Document: Story = {};
export const Bookmark: Story = { args: { citation: { slug: 'lily', kind: 'bookmark', ref: '12' } } };
export const PrivateBookmark: Story = {
  args: { citation: { slug: 'lily', kind: 'bookmark', ref: '12' } },
  parameters: env({ api: chatApi({ bookmarkDetail: { bookmark: bookmark(12, { line: null, private: true }), span: [] } }) }),
};
export const RecordKind: Story = { args: { citation: { slug: 'lily', kind: 'position', ref: '4' } } };
export const Loading: Story = { parameters: env({ api: { document: PENDING } }) };
export const Unreadable: Story = { parameters: env({ api: { document: fail(404, 'No such document.') } }) };
export const Closed: Story = { args: { citation: null } };

// Following the chip (client#38): the server's notices, or its reason.
const follow = (over: object) => ({ citation: 'lily:journal/2026-11-29', resolved: true, label: '29 November', notices: [], opens: null, content: null, reason: null, words: null, ...over });
export const ChangedSince: Story = {
  args: { citation: { slug: 'lily', kind: 'journal', ref: '2026-11-29', pin: 'abc1234' } },
  parameters: env({
    api: chatApi({
      document: doc,
      citationFollow: follow({ notices: [{ reason: 'changed_since', words: 'cited at abc1234; changed since; @abc1234 reads the cited version', to: null }] }),
    }),
  }),
};
export const Unresolved: Story = {
  args: { citation: { slug: 'lily', kind: 'writing', ref: 'gone' } },
  parameters: env({ api: chatApi({ citationFollow: follow({ resolved: false, label: null, reason: 'no_such_document', words: 'no such document' }), document: fail(404, 'No such document.') }) }),
};
