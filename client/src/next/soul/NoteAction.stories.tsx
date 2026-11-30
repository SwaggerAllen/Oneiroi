import type { Meta, StoryObj } from '@storybook/react-vite';
import { NoteAction, PageHead } from './NoteAction';

// A consent-shaped action: it goes only with a note (spec §6.12).
const meta = {
  title: 'Soul/NoteAction',
  component: NoteAction,
  args: { label: 'Affirm', confirm: 'Affirm with this note', placeholder: 'Why, for Lily to read.', run: (_note: string): Promise<unknown> => Promise.resolve(), area: ['soul'] },
} satisfies Meta<typeof NoteAction>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = {};

export const Primary: Story = { args: { primary: true, label: 'Agree to version 2', confirm: 'Agree with this note' } };

/** A note the route does not require. */
export const NoteOptional: Story = { args: { optional: true } };

/** The run is refused: what the server said shows under it. */
export const Refused: Story = { args: { run: (): Promise<unknown> => Promise.reject(new Error('Lily has already answered this.')) } };

/** The head every Soul page opens with. */
export const Head: StoryObj<typeof PageHead> = {
  render: () => <PageHead title="Habits" lead="Lily's habits, ranked by how strongly she keeps them." onBack={() => undefined} />,
};
