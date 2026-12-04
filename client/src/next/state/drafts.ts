import { useCallback } from 'react';
import { create } from 'zustand';

// What you have typed and not yet sent or saved (client#31; Andrew,
// 2026-12-04: "let's avoid losing input contents on navigation"). A
// draft is kept under a stable identity, never under the component that
// shows it: the subject, the surface, and the conversation or record it
// is for (`draftKey(residentId, 'chat')`, `draftKey(residentId, 'edit',
// path)`). So a page left and opened again, a subject switched away from
// and back, or a tab re-tapped, finds its words where they were. Sending
// or saving clears it; so does writing it back to what it started as. Kept in this
// tab's session storage, so a reload keeps it too and a closed tab lets
// it go; where the storage is refused, kept in memory for the visit.

const STORE = 'oneiroi.drafts';

const load = (): Record<string, string> => {
  try {
    const raw = sessionStorage.getItem(STORE);
    const parsed: unknown = raw ? JSON.parse(raw) : {};
    if (!parsed || typeof parsed !== 'object') return {};
    return Object.fromEntries(Object.entries(parsed).filter((e): e is [string, string] => typeof e[1] === 'string'));
  } catch {
    return {};
  }
};

const save = (drafts: Record<string, string>) => {
  try {
    if (Object.keys(drafts).length === 0) sessionStorage.removeItem(STORE);
    else sessionStorage.setItem(STORE, JSON.stringify(drafts));
  } catch {
    // kept in memory for this visit
  }
};

interface Drafts {
  drafts: Record<string, string>;
  /** Keeps a draft; null forgets it. */
  put: (key: string, text: string | null) => void;
}

export const useDrafts = create<Drafts>((set) => ({
  drafts: load(),
  put: (key, text) =>
    set((s) => {
      if (s.drafts[key] === (text ?? undefined)) return {};
      const drafts = { ...s.drafts };
      if (text === null) delete drafts[key];
      else drafts[key] = text;
      save(drafts);
      return { drafts };
    }),
}));

/** A draft's identity: its parts, joined. */
export const draftKey = (...parts: (string | number)[]) => parts.join('|');

/**
 * A text field's value kept as a draft under `key`, in place of
 * `useState('')`: `[value, setValue, clear]`. `initial` shows while
 * nothing is drafted (a file's saved text, for an editor); setting the
 * value back to it forgets the draft, so for an empty field setting ''
 * (sent) does. `clear` forgets it whatever it holds (saved, cancelled).
 */
export function useDraft(key: string, initial = ''): [string, (text: string) => void, () => void] {
  const drafted = useDrafts((s) => s.drafts[key]);
  const put = useDrafts((s) => s.put);
  const set = useCallback((text: string) => put(key, text === initial ? null : text), [put, key, initial]);
  const clear = useCallback(() => put(key, null), [put, key]);
  return [drafted ?? initial, set, clear];
}

/** Whether a draft is kept under `key`. */
export const useHasDraft = (key: string) => useDrafts((s) => key in s.drafts);
