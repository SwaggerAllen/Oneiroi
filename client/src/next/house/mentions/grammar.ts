/**
 * The client's reader of mentions (seshat/turns#4): the same grammar the
 * server's two readers apply, so the list never offers text the server
 * reads differently. `namedAmong` is the house's reader (who a post's
 * words name: `@all`, a member's handle); `parseTasks` the task mention
 * reader (`@T<n>`, `@T<n>-<resident>`, `@T<n>-<resident>-coder` and a
 * resident's plain `@<name>`). The shared table, `grammar.json`, holds
 * all three to the same answer (`grammar.test.ts`, and on the server
 * `test/oneiroi/seshat/mention_grammar_test.exs`).
 *
 * A word character is the server's `\w` read with Unicode: a letter, a
 * number, a nonspacing mark or connector punctuation (underscore among
 * them), never JavaScript's ASCII `\w`. A digit, where a number may not
 * go on, is any script's decimal digit; a number itself is 0 to 9 alone.
 */

export const WORD = '[\\p{L}\\p{N}\\p{Mn}\\p{Pc}]';
const DIGIT = '\\p{Nd}';

// A handle as literal text: in a Unicode pattern only the syntax characters may be escaped.
const escape = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

/** A member as the readers know it: its kind, id and handles (gaia#89). */
export interface Handled {
  kind: 'resident' | 'witness';
  id: string;
  handles: string[];
}

const ALL = new RegExp(`(?<![${WORD.slice(1, -1)}@])@all(?![${WORD.slice(1, -1)}-])`, 'iu');

/** Whether `text` mentions this handle by the house's rule: `@` not after a word character or `@`, the handle not followed by one or `-`. */
export function mentions(text: string, handle: string): boolean {
  const w = WORD.slice(1, -1);
  return new RegExp(`(?<![${w}@])@${escape(handle)}(?![${w}-])`, 'iu').test(text);
}

/** Who `text` names among these members (the house's reader): every one for `@all`, else each with a handle it mentions. */
export function namedAmong<M extends Handled>(members: M[], text: string): M[] {
  if (ALL.test(text)) return members;
  return members.filter((m) => m.handles.some((h) => mentions(text, h)));
}

/** A name after `@T<n>-` no resident has, as the words have it (empty when nothing usable follows the hyphen). */
export type Who = string | { unknown: string };

/** What the task mention reader finds: numbers as their digits, since one may be too large for a number. */
export interface Found {
  bare: string[];
  sessions: [string, Who][];
  coders: [string, Who][];
  plain: string[];
}

const TASK = new RegExp(`(?<![${WORD.slice(1, -1)}@])@T([0-9]+)(?![${DIGIT}\\p{L}_])`, 'giu');

/** The residents' handles longest first, as the server tries them. */
const longestFirst = (hs: string[]) => [...hs].sort((a, b) => b.length - a.length);

function named(rest: string, residents: Handled[]): { id: string; coder: boolean } | null {
  const w = WORD.slice(1, -1);
  for (const r of residents) {
    for (const h of longestFirst(r.handles)) {
      const m = new RegExp(`^-${escape(h)}(-coder)?(?![${w}-])`, 'iu').exec(rest);
      if (m) return { id: r.id, coder: !!m[1] };
    }
  }
  return null;
}

function unknown(rest: string): { coder: boolean; word: string } {
  const w = WORD.slice(1, -1);
  const word = new RegExp(`^-([${w}.'-]+)`, 'u').exec(rest)?.[1] ?? '';
  const coder = /^(.+)-coder$/iu.exec(word);
  return coder ? { coder: true, word: coder[1] } : { coder: false, word };
}

const uniqBy = <T>(xs: T[], key: (x: T) => string) => {
  const seen = new Set<string>();
  return xs.filter((x) => (seen.has(key(x)) ? false : (seen.add(key(x)), true)));
};

/** What `text` names as the task mention reader reads it, against these residents. */
export function parseTasks(text: string, residents: Handled[]): Found {
  const bare: string[] = [];
  const sessions: [string, Who][] = [];
  const coders: [string, Who][] = [];
  for (const m of text.matchAll(TASK)) {
    const n = m[1].replace(/^0+(?=\d)/, '');
    const rest = text.slice((m.index ?? 0) + m[0].length);
    if (!rest.startsWith('-')) {
      bare.push(n);
      continue;
    }
    const found = named(rest, residents);
    if (found) (found.coder ? coders : sessions).push([n, found.id]);
    else {
      const u = unknown(rest);
      (u.coder ? coders : sessions).push([n, { unknown: u.word }]);
    }
  }
  const w = WORD.slice(1, -1);
  const plain = residents.filter((r) => r.handles.some((h) => new RegExp(`(?<![${w}@-])@${escape(h)}(?![${w}-])`, 'iu').test(text))).map((r) => r.id);
  const key = ([n, who]: [string, Who]) => `${n}|${typeof who === 'string' ? who : `?${who.unknown}`}`;
  return { bare: [...new Set(bare)], sessions: uniqBy(sessions, key), coders: uniqBy(coders, key), plain };
}
