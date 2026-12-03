import type { Meta, StoryObj } from '@storybook/react-vite';
import type { ReactNode } from 'react';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { Rebuilt, Residents, Verified } from './Residents';
import { rebuilt, rebuiltNothing, residents, verifyDiffers, verifyMatches, verifyNone, verifyUndecodable } from './storyData';
import * as css from './operator.css';

// The operator's Residents tab (client#25): each resident with Verify
// snapshot and Rebuild snapshot (asked twice), then each answer's shape.
const meta = { title: 'Operator/Residents', component: Residents } satisfies Meta<typeof Residents>;
export default meta;
type Story = StoryObj<typeof meta>;

const api = { opsResidents: { residents }, verifySnapshot: verifyDiffers, rebuildSnapshot: rebuilt };

export const Typical: Story = { parameters: env({ api, width: 'wide' }) };
export const Phone: Story = { parameters: env({ api }) };
export const Narrow: Story = { parameters: env({ api, width: 'narrow' }) };
export const Loading: Story = { parameters: env({ api: { opsResidents: PENDING } }) };
export const Unreadable: Story = { parameters: env({ api: { opsResidents: fail(500) } }) };
/** Press Rebuild twice: the server refuses a resident who is not snapshotted, naming the check. */
export const RebuildRefused: Story = {
  parameters: env({ api: { opsResidents: { residents }, rebuildSnapshot: fail(422, 'Lily is not snapshotted: there is nothing to rebuild.') } }),
};

const Panel = ({ children }: { children: ReactNode }) => <div className={css.card}>{children}</div>;
export const VerifyMatches: Story = { render: () => <Panel><Verified v={verifyMatches} /></Panel> };
export const VerifyDiffers: Story = { render: () => <Panel><Verified v={verifyDiffers} /></Panel> };
export const VerifyUndecodable: Story = { render: () => <Panel><Verified v={verifyUndecodable} /></Panel> };
export const VerifyNoSnapshot: Story = { render: () => <Panel><Verified v={verifyNone} /></Panel> };
export const RebuildRecorded: Story = { render: () => <Panel><Rebuilt r={rebuilt} /></Panel> };
export const RebuildNothingRecorded: Story = { render: () => <Panel><Rebuilt r={rebuiltNothing} /></Panel> };
