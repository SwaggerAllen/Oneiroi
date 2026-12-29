import type { Meta, StoryObj } from '@storybook/react-vite';
import { useRef, useState } from 'react';
import { userEvent, within } from 'storybook/test';
import { env, HOUSE, LILY } from '../../../stories/env';
import { PENDING, type ApiMocks } from '../../../stories/mockApi';
import { CitationPicker } from './CitationPicker';
import { CitePlus } from './CitePlus';

// The citation picker (client#47 to client#51), open over an input; each
// play types and selects as a person would.

const SRV = 'oneiroi.example';
const COMMIT = '3f9c2e1d4b5a6978a0b1c2d3e4f5061728394a5b';
const api: ApiMocks = {
  me: { account_id: 'a1', email: 'andrew@example.com', residents: ['r1', 'r2'], server: SRV },
  residents: [LILY, { id: 'r2', slug: 'scarlett', name: 'Scarlett' }] as never,
  householdShelf: { slug: 'strut', contract: '', total: 0, from: 0, next: null, threads: [], documents: [] } as never,
  householdSearch: {
    q: 'week',
    scope: 'everything',
    results: [
      { type: 'document', path: 'plans/week.md', title: 'The week', at: null, snippet: 'What the house does this week.' },
      { type: 'thread', path: 'threads/plans', title: 'Plans', at: null, snippet: 'On the week ahead.' },
    ],
  },
  householdRead: ((path: string) => ({
    path,
    title: path.startsWith('threads/') ? 'Plans' : 'The week',
    content: 'What the house does this week: the essay, the walk, the herons.',
    commit: COMMIT,
    cited_as: `house/strut:${path.startsWith('threads/') ? `thread/${path.slice(8)}` : `doc/${path}`}@${COMMIT.slice(0, 12)}`,
    replies: [1, 2, 3].map((n) => ({ path: `r${n}`, meta: { reply: String(n), by: n === 2 ? 'Andrew' : 'Lily' }, body: `Reply ${n}: the river moved.` })),
  })) as never,
  search: {
    q: 'week',
    scope: 'everything',
    results: [
      { type: 'document', ref: { path: 'design/week.md' }, title: 'Her week', snippet: 'Her plans for the week.', at: null, score: null },
      { type: 'scene', ref: { day: '2026-12-01', id: null, path: 'scenes/walk.md' }, title: 'The walk', snippet: '', at: null, score: null },
    ],
  },
  householdReach: { documents: [{ path: 'design/week.md', commit: COMMIT, reach: 'promotable' }] },
  versions: { path: 'design/week.md', current: 'v3', versions: [{ version: 'v3', current: true, commit: COMMIT }] } as never,
  citationFollow: ((_id: string, c: string) => ({ citation: c, content: 'Her plans for the week, in full.', label: 'Her week', notices: [], opens: { commit: COMMIT, path: 'design/week.md' }, reason: null, resolved: true, words: null })) as never,
  letterAddresses: ['The house conversation', 'andrew@example.com'],
  queue: { tasks: [{ number: 195, title: 'The citation picker' }] } as never,
};

const meta = {
  title: 'Shell/CitationPicker',
  component: CitationPicker,
  args: { scope: { kind: 'house' }, onInsert: () => undefined, onCancel: () => undefined },
  parameters: env({ subject: HOUSE, width: 'wide', api }),
} satisfies Meta<typeof CitationPicker>;
export default meta;
type Story = StoryObj<typeof meta>;

const body = () => within(document.body);
const search = (words: string, pick?: RegExp) => async () => {
  await userEvent.type(await body().findByRole('combobox'), words);
  if (pick) await userEvent.click(await body().findByRole('option', { name: pick }));
};

/** Opened over the house's composer with nothing typed: Recent. */
export const Opened: Story = {};

export const Results: Story = { play: search('week') };

export const Preview: Story = { play: search('week', /The week/) };

export const Reading: Story = { play: search('week', /The week/), parameters: env({ subject: HOUSE, width: 'wide', api: { ...api, householdRead: PENDING } }) };

export const NoServerName: Story = { play: search('week', /The week/), parameters: env({ subject: HOUSE, width: 'wide', api: { ...api, me: { account_id: 'a1', email: 'andrew@example.com', residents: ['r1'], server: null } } }) };

export const Overlap: Story = { args: { overlap: true }, play: search('week', /The week/) };

export const AStep: Story = { play: search('195.1') };

/** Her chat's box, the filter on: her document promotable, with Propose promotion. */
export const HerWorkspace: Story = {
  args: { scope: { kind: 'resident', who: LILY } },
  parameters: env({ subject: LILY, width: 'wide', api }),
  play: async () => {
    await userEvent.click(await body().findByRole('button', { name: 'This workspace' }));
    await search('week', /Her week/)();
  },
};

export const Succession: Story = { args: { scope: { kind: 'succession' } }, play: search('week') };

export const FeedbackSheet: Story = { args: { filter: false }, play: search('week') };

export const Phone: Story = { parameters: env({ subject: HOUSE, width: 'phone', api }), play: search('week', /The week/) };

/** The "+" beside an input, as every listed input carries it. */
export const BesideAnInput: StoryObj<typeof CitePlus> = {
  render: () => {
    const Input = () => {
      const ref = useRef<HTMLTextAreaElement>(null);
      const [value, setValue] = useState('see ');
      return (
        <div style={{ display: 'flex', gap: 8, padding: 24 }}>
          <textarea ref={ref} aria-label="Your note" value={value} onChange={(e) => setValue(e.target.value)} rows={3} style={{ flex: 1 }} />
          <CitePlus target={ref} value={value} onChange={setValue} />
        </div>
      );
    };
    return <Input />;
  },
};
