import type { Meta, StoryObj } from '@storybook/react-vite';
import type { ComponentType } from 'react';
import type { Position } from '../../api/client';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { fail, PENDING, type ApiMocks } from '../../stories/mockApi';
import { Commitments, Habits, Letters, Positions, Predictions, Seeds, SoulLines } from './Character';
import { commitments, habits, intentions, predictions, seeds, selfLetters, soulLines } from './storyData';

// Character's pages (spec §6.17): one story per page, and each page's
// empty, loading and failed states through the `page` arg.
const PAGES: Record<string, ComponentType<{ onBack: () => void }>> = { Habits, Seeds, Commitments, Positions, Predictions, Letters, SoulLines };

function Page({ page }: { page: keyof typeof PAGES }) {
  const P = PAGES[page];
  return <P onBack={() => undefined} />;
}

const meta = { title: 'Soul/Character', component: Page, args: { page: 'Habits' }, argTypes: { page: { control: 'select', options: Object.keys(PAGES) } } } satisfies Meta<typeof Page>;
export default meta;
type Story = StoryObj<typeof meta>;

const positions: Position[] = [
  { number: 2, statement: 'Slow reading is a kind of attention.', session_key: 's-9', turn_ref: 't-4', replaces: 1, replaced_by: null, taken_at: '2026-11-20T09:00:00Z', replaced_at: null },
  { number: 1, statement: 'Reading fast is fine.', session_key: 's-2', turn_ref: 't-1', replaces: null, replaced_by: 2, taken_at: '2026-10-10T09:00:00Z', replaced_at: '2026-11-20T09:00:00Z' },
];

const typical: ApiMocks = { habits, seeds, intentions, commitments, positions, predictions, selfLetters, soulLines };
const empty: ApiMocks = { habits: [], seeds: [], intentions: [], commitments: [], positions: [], predictions: { open: [], resolved: [], tally: {} }, selfLetters: { letters: [], receipts: [] }, soulLines: [] };
const failing: ApiMocks = Object.fromEntries(Object.keys(typical).map((k) => [k, fail(500)]));

export const HabitsPage: Story = { args: { page: 'Habits' }, parameters: env({ api: typical }) };
export const SeedsPage: Story = { args: { page: 'Seeds' }, parameters: env({ api: typical }) };
/** Seeds whose intentions could not be read: the seeds still stand, the intentions say why they are missing. */
export const SeedsIntentionsFailed: Story = { args: { page: 'Seeds' }, parameters: env({ api: { seeds, intentions: fail(500) } }) };
export const CommitmentsPage: Story = { args: { page: 'Commitments' }, parameters: env({ api: typical }) };
export const PositionsPage: Story = { args: { page: 'Positions' }, parameters: env({ api: typical }) };
export const PredictionsPage: Story = { args: { page: 'Predictions' }, parameters: env({ api: typical }) };
/** Reading her letters leaves a receipt: they load only once he says so. */
export const LettersPage: Story = { args: { page: 'Letters' }, parameters: env({ api: typical }) };
export const SoulLinesPage: Story = { args: { page: 'SoulLines' }, parameters: env({ api: typical }) };

export const Empty: Story = { parameters: env({ api: empty }) };
export const Loading: Story = { parameters: env({ api: { habits: PENDING } }) };
export const Failed: Story = { parameters: env({ api: failing }) };
export const LongTextNarrow: Story = {
  args: { page: 'SoulLines' },
  parameters: env({ width: 'narrow', api: { soulLines: soulLines.map((l) => ({ ...l, text: LONG })) } }),
};
