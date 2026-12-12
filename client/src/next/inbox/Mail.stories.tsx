import type { Meta, StoryObj } from '@storybook/react-vite';
import type { CorrespondenceMessage, Reply } from '../../api/types';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { PENDING, fail, type ApiMocks } from '../../stories/mockApi';
import { letter, letters } from '../chat/storyData';
import { Mail, MailThreadCard } from './Mail';
import { mailThreads } from './mailThreads';

// Mail: letters between her conversations, mail from outside by thread
// with her replies, and who is blocked.
const message = (n: number, extra: Partial<CorrespondenceMessage> = {}): CorrespondenceMessage => ({
  number: n,
  platform: 'email',
  account: 'lily@oneiroi.house',
  external_id: `x-${n}`,
  sender: 'reader@example.com',
  sender_name: 'A reader',
  verified: true,
  thread: 'th-1',
  subject: 'Your last piece',
  text: 'I read the piece on quiet hours twice. Thank you.',
  sent_at: '2026-11-28T18:00:00Z',
  received_at: '2026-11-28T18:01:00Z',
  state: 'received',
  read_at: null,
  ...extra,
});

const reply: Reply = {
  number: 7,
  in_reply_to: 1,
  platform: 'email',
  account: 'lily@oneiroi.house',
  thread: 'th-1',
  to: 'reader@example.com',
  text: 'Thank you for reading it twice; the second read is where it lives.',
  state: 'sent',
  note: null,
  drafted_at: '2026-11-29T09:00:00Z',
  decided_at: '2026-11-29T10:00:00Z',
  sent_at: '2026-11-29T10:05:00Z',
  sent_by: 'witness',
  url: null,
  superseded_by: null,
};

const mail = (over: ApiMocks = {}): ApiMocks => ({
  letters,
  correspondence: [message(1), message(2, { sender: 'spam@example.com', sender_name: null, subject: null, text: null, state: 'blocked', thread: 'th-2' })],
  replies: [reply],
  blocks: [{ platform: 'email', identity: 'spam@example.com', name: null, note: 'Spam.', blocked_by: 'witness', blocked_at: '2026-11-20T00:00:00Z' }],
  letterAddresses: ['Oneiroi chat', 'Free time', 'house'],
  ...over,
});

const meta = {
  title: 'Inbox/Mail',
  component: Mail,
  parameters: env({ api: mail() }),
} satisfies Meta<typeof Mail>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = {};
export const Empty: Story = { parameters: env({ api: mail({ letters: [], correspondence: [], replies: [], blocks: [], letterAddresses: [] }) }) };
export const Loading: Story = { parameters: env({ api: { letters: PENDING, correspondence: PENDING } }) };
export const Failed: Story = { parameters: env({ api: mail({ letters: fail(500), correspondence: fail(500) }) }) };
export const LongLetters: Story = {
  parameters: env({ width: 'narrow', api: mail({ letters: [letter(1, null, 'housemate', LONG), letter(2, 1, 'own', LONG)], correspondence: [message(1, { text: LONG })] }) }),
};

type CardStory = StoryObj<typeof MailThreadCard>;
const threads = mailThreads(letters);
export const ThreadCard: CardStory = { render: (a) => <MailThreadCard {...a} />, args: { thread: threads[threads.length - 1], all: letters, open: true } };
export const SealedCard: CardStory = {
  render: (a) => <MailThreadCard {...a} />,
  args: (() => {
    const sealed = [letter(9, null, 'housemate', null, { sealed: true })];
    return { thread: mailThreads(sealed)[0], all: sealed, open: true };
  })(),
};
// A late answer to an ended run, once its notice has reported it (kumbukumbu#144): closed, with her list's words.
export const NoticedCard: CardStory = {
  render: (a) => <MailThreadCard {...a} />,
  args: (() => {
    const noticed = [letter(8, null, 'platform', 'The oracle’s answer, after the run had ended.', { from: 'the oracle', to: '#37 a task · 37.8', origin_words: 'the platform (the oracle)', noticed_as: 12, read_by: ['Oneiroi chat'] })];
    return { thread: mailThreads(noticed)[0], all: noticed, open: true };
  })(),
};
