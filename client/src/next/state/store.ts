// Device state (client-state.md): what only this device knows. Server
// state lives in the query cache, never here; where you are lives in the
// address (client#30, `routes.ts`), never here.

import { create } from 'zustand';
import { DEFAULT_SEEDS, type Seeds } from '../theme/derive';

export type Connection = 'connected' | 'connecting' | 'offline';
export type Overlay = 'bell' | 'push' | 'settings' | 'feedback' | 'theme' | 'subject' | 'succession' | null;

export interface Presence {
  state: 'idle' | 'queued' | 'thinking' | 'writing' | 'tool';
  /** Whose turn this is: the indicator shows only on her own screens (2026-11-17). */
  residentId?: string;
  detail?: string; // the tool's name
  since?: number; // ms epoch, for the timer
  lastReply?: string; // ISO instant
}

interface ShellState {
  connection: Connection;
  offlineSince: number | null;
  cursor: number | null; // the last notice position seen (apsu#24)
  /** The client build the server named when this page first joined (apsu#35), or null. */
  build: string | null;
  /** The server has since named another build: this page runs code from before a deploy. */
  newBuild: boolean;
  presence: Presence;
  /** Each resident's own indicator, kept while you are elsewhere (2026-11-23). */
  presences: Record<string, Presence>;
  searchOpen: boolean;
  overlay: Overlay;
  /** The seeds on screen now: a try-on, else this device's override, else hers (P8). */
  seeds: Seeds;
  /** Seeds worn for a moment, to judge a proposal or an edit before keeping it. */
  tryOn: Seeds | null;
  setSeeds: (s: Seeds) => void;
  setTryOn: (s: Seeds | null) => void;
  setOverlay: (o: Overlay) => void;
  setConnection: (c: Connection, now?: number) => void;
  setCursor: (p: number) => void;
  /** A channel joined and named the build it serves (apsu#35). */
  sawBuild: (b: string | null | undefined) => void;
  setPresence: (p: Presence) => void;
  setSearchOpen: (open: boolean) => void;
}

export const useShell = create<ShellState>((set) => ({
  build: null,
  newBuild: false,
  connection: 'connecting',
  offlineSince: null,
  cursor: null,
  presence: { state: 'idle' },
  presences: {},
  searchOpen: false,
  overlay: null,
  seeds: DEFAULT_SEEDS,
  tryOn: null,
  setSeeds: (seeds) => set({ seeds }),
  setTryOn: (tryOn) => set({ tryOn }),
  setOverlay: (overlay) => set({ overlay }),
  setConnection: (connection, now = Date.now()) =>
    set((s) => ({
      connection,
      offlineSince: connection === 'connected' ? null : (s.offlineSince ?? now),
    })),
  sawBuild: (b) =>
    set((s) => {
      if (!b) return {};
      if (s.build === null) return { build: b };
      return b === s.build ? {} : { newBuild: true };
    }),
  setCursor: (cursor) => set((s) => ({ cursor: Math.max(cursor, s.cursor ?? 0) })),
  setPresence: (presence) =>
    set((s) => (presence.residentId ? { presence, presences: { ...s.presences, [presence.residentId]: presence } } : { presence })),
  setSearchOpen: (searchOpen) => set({ searchOpen }),
}));
