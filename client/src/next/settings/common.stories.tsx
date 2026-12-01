import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { Card, Confirm, Field, Said, Select, TextArea } from './common';

// The settings pages' shared parts, together in a card as they appear.
function Parts({ title, said, refused, witness }: { title: string; said: string; refused: boolean; witness: boolean }) {
  return (
    <Card title={title} witness={witness}>
      <Field label="Name" defaultValue="Lily" />
      <TextArea label="Note" defaultValue="Why this changed." />
      <Select label="Period" value="week" onChange={() => undefined}>
        <option value="day">Day</option>
        <option value="week">Week</option>
      </Select>
      <Confirm label="Revoke" confirm="Revoke — sure?" onConfirm={() => undefined} />
      <Said said={said ? { text: said, refused } : null} />
    </Card>
  );
}

const meta = {
  title: 'Settings/Common',
  component: Parts,
  args: { title: 'A card', said: 'Saved.', refused: false, witness: false },
} satisfies Meta<typeof Parts>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Typical: Story = {};
export const Refused: Story = { args: { said: 'The server refused: the cap must be a number.', refused: true } };
export const WitnessCard: Story = { args: { witness: true, said: '' } };
export const LongText: Story = { args: { title: LONG, said: LONG } };
