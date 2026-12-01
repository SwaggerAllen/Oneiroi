import type { Meta, StoryObj } from '@storybook/react-vite';
import { fn, userEvent, within } from 'storybook/test';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { Auth } from './Auth';

// Welcome in: the front door's state (closed, invite, open) decides
// whether signing up is offered at all.
const meta = {
  title: 'Onboarding/Auth',
  component: Auth,
  args: { start: 'new', onBack: fn(), onIn: fn() },
  parameters: env({ api: { door: { state: 'invite' } } }),
} satisfies Meta<typeof Auth>;
export default meta;
type Story = StoryObj<typeof meta>;

export const InviteOnly: Story = {};

export const Open: Story = { parameters: env({ api: { door: { state: 'open' } } }) };

/** The door closed: sign in only. */
export const Closed: Story = { parameters: env({ api: { door: { state: 'closed' } } }) };

export const SignIn: Story = { args: { start: 'in' } };

/** Reading the door: shown as closed until it answers. */
export const Loading: Story = { parameters: env({ api: { door: PENDING } }) };

/** A wrong password: the server's words, said under the form. */
export const Refused: Story = {
  args: { start: 'in' },
  parameters: env({ api: { door: { state: 'invite' }, login: fail(401, 'That email and password do not match.') } }),
  play: async ({ canvasElement }) => {
    const page = within(canvasElement);
    await userEvent.type(page.getByLabelText('Email'), 'witness@example.com');
    await userEvent.type(page.getByLabelText('Password'), 'wrong');
    await userEvent.click(page.getByRole('button', { name: 'Sign in' }));
  },
};

export const Narrow: Story = { parameters: env({ width: 'narrow', api: { door: { state: 'open' } } }) };
