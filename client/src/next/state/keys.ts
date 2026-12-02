/**
 * The query keys every area shares (client#15): the account's, the
 * residents list, unread counts, and a resident's root, under which each
 * area keeps its own (`soul/keys.ts`, `records/keys.ts`, ...). One root
 * per resident, so a notice or a subject switch reads all of hers again.
 */

/** The signed-in account and what hangs off it: `meKey()`, `meKey('push-config')`. */
export const meKey = (...rest: unknown[]): unknown[] => ['me', ...rest];

/** The residents this account witnesses. */
export const residentsKey = (...rest: unknown[]): unknown[] => ['residents', ...rest];

/** The unread counts. */
export const unreadKey = (...rest: unknown[]): unknown[] => ['unread', ...rest];

/** A resident's root, or a key under it: `residentKey(id, 'bell')`. */
export const residentKey = (id: string | null | undefined, ...rest: unknown[]): unknown[] => ['resident', id, ...rest];
