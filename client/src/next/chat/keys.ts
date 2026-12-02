import { residentKey } from '../state/keys';

/** The query keys of the chat (screen:next-chat): a conversation's reads, under the resident. */
export const chatKey = (id: string | null | undefined, ...rest: unknown[]): unknown[] => residentKey(id, 'chat', ...rest);

/** Her conversations' list and what schedules them. */
export const sessionsKey = (id: string | null | undefined, ...rest: unknown[]): unknown[] => residentKey(id, 'sessions', ...rest);
