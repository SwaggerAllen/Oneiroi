import type { Meta, StoryObj } from '@storybook/react-vite';
import type { BookmarkProposal, Revision, SoulEdit } from '../../api/client';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { Proposals, Revisions, Tags } from './Between';
import { tags } from './storyData';

// What passes between them: her tags, his revisions, his proposals.
const meta = { title: 'Soul/Between', component: Tags, args: { onBack: () => undefined } } satisfies Meta<typeof Tags>;
export default meta;
type Story = StoryObj<typeof meta>;

const revisions: Revision[] = [
  { number: 2, target_kind: 'position', target_id: '1', kind: 'stance', text: 'She reads slowly on purpose.', note: 'From the November talk.', state: 'proposed', by: { kind: 'witness', id: 'a1' }, at: '2026-11-28T09:00:00Z', decided_at: null, decision_note: null },
  { number: 1, target_kind: 'bookmark', target_id: '2', kind: 'fact', text: 'The song was Gymnopédie No. 1.', note: null, state: 'applied', by: { kind: 'witness', id: 'a1' }, at: '2026-11-10T09:00:00Z', decided_at: '2026-11-10T09:00:00Z', decision_note: null },
];

const edits: SoulEdit[] = [
  { ref: 'se-1', file: 'GOALS.md', content: '- walk to the lake', note: 'one more', state: 'open', proposed_by: { kind: 'witness', id: 'a1' }, proposed_at: '2026-11-29T09:00:00Z' },
  { ref: 'se-0', file: 'SOUL.md', content: 'I am.', note: 'shorter', state: 'answered', proposed_by: { kind: 'witness', id: 'a1' }, proposed_at: '2026-11-01T09:00:00Z', answer: { decision: 'declined', note: 'Not shorter.', at: '2026-11-02T09:00:00Z' } },
];

const proposals: BookmarkProposal[] = [
  { ref: 'bp-1', session_key: 's1', anchor_ref: 't3', line: 'when she laughed at the heron', note: 'worth keeping', state: 'open', proposed_by: { kind: 'witness', id: 'a1' }, proposed_at: '2026-11-29T09:00:00Z' },
];

export const TagsPage: Story = { parameters: env({ api: { tags } }) };
export const TagsEmpty: Story = { parameters: env({ api: { tags: [] } }) };
export const TagsLoading: Story = { parameters: env({ api: { tags: PENDING } }) };
export const TagsFailed: Story = { parameters: env({ api: { tags: fail(500) } }) };

export const RevisionsPage: Story = { render: (a) => <Revisions {...a} />, parameters: env({ api: { revisions } }) };
export const RevisionsEmpty: Story = { render: (a) => <Revisions {...a} />, parameters: env({ api: { revisions: [] } }) };

export const ProposalsPage: Story = { render: (a) => <Proposals {...a} />, parameters: env({ api: { soulEdits: edits, bookmarkProposals: proposals } }) };
export const ProposalsEmpty: Story = { render: (a) => <Proposals {...a} />, parameters: env({ api: { soulEdits: [], bookmarkProposals: [] } }) };
export const ProposalsLongNarrow: Story = {
  render: (a) => <Proposals {...a} />,
  parameters: env({ width: 'narrow', api: { soulEdits: edits.map((e) => ({ ...e, content: LONG, note: LONG })), bookmarkProposals: proposals.map((p) => ({ ...p, line: LONG })) } }),
};
