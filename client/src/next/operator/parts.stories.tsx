import type { Meta, StoryObj } from '@storybook/react-vite';
import { Card, Field, RevokeWithNote, SaidLine } from './parts';

// The operator's small parts, each in its states.
const meta: Meta = { title: 'Operator/Parts' };
export default meta;

export const CardWithField: StoryObj = {
  render: () => (
    <Card title="A CARD" label="A card">
      <Field label="Account email" placeholder="someone@example.com" />
    </Card>
  ),
};
export const Said: StoryObj = { render: () => <SaidLine said={{ text: 'Granted Admin to help@example.com.', refused: false }} /> };
export const Refused: StoryObj = { render: () => <SaidLine said={{ text: 'No such account.', refused: true }} /> };
export const Revoke: StoryObj = { render: () => <RevokeWithNote what="Admin from help@example.com" busy={false} onRevoke={() => undefined} /> };
export const RevokeBusy: StoryObj = { render: () => <RevokeWithNote what="Admin" busy onRevoke={() => undefined} /> };
