import { residentKey } from '../state/keys';

/** The query keys of the chat (screen:next-chat): a conversation's reads, under the resident. */
export const chatKey = (id: string | null | undefined, ...rest: unknown[]): unknown[] => residentKey(id, 'chat', ...rest);

/**
 * Her main session's key (client#183): read once a sign-in, under a root
 * of its own rather than the chat's, since its read is a POST that opens
 * the session and no notice can change the key. Under the chat's keys
 * every chat notice re-sent it, once a second through a burst.
 */
export const mainSessionKey = (id: string | null | undefined): unknown[] => ['main-session', id];

/** Her conversations' list and what schedules them. */
export const sessionsKey = (id: string | null | undefined, ...rest: unknown[]): unknown[] => residentKey(id, 'sessions', ...rest);
