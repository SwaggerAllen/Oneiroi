import type { Meta, StoryObj } from '@storybook/react-vite';
import { userEvent, within } from 'storybook/test';
import { CopyButton } from './CopyButton';

// Says what happened: "Copied" for two seconds, or that it could not.
const meta = { title: 'Shared/CopyButton', component: CopyButton, args: { text: 'git clone https://example.com/lily.git' } } satisfies Meta<typeof CopyButton>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Idle: Story = {};

export const OwnLabel: Story = { args: { label: 'Copy the clone command' } };

/** Pressed: "Copied", or "Couldn't copy" where the browser refuses the clipboard. */
export const Pressed: Story = {
  play: async ({ canvasElement }) => {
    await userEvent.click(within(canvasElement).getByRole('button'));
  },
};
