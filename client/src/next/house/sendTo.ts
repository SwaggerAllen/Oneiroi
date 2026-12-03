import type { StepRecipient } from '../../api/types';

/** Who a message may go to, as a step thread's read names them (client#18). */
export type Recipient = StepRecipient;

/** What a Send to choice says beside the dropdown (the threads contract): what pressing send does. */
export const sendHint = (to: Recipient | null) => (to ? `Wakes only ${to.name}` : 'Starts a round');
