// One socket for everything (client-state.md): the resident's change
// notices now, the open session's stream in P1. The socket token lives
// five minutes (brain#6), so it is re-minted before each (re)connect.

import type { QueryClient } from '@tanstack/react-query';
import { Socket, type Channel } from 'phoenix';
import { api } from '../../api/client';
import type { RegressionCard, RunEnd } from '../../api/types';
import { useShell } from '../state/store';
import { BELLS, HOUSE_ARRANGING, HOUSE_BACKLOG, fresh, houseKeys, isBell, keysFor, type Notice } from './notices';
import { residentKey, unreadKey } from '../state/keys';

const CURSOR_KEY = 'oneiroi.next.cursor';

/**
 * A regression run as it answers (eunomia#30): each card, blind, as the
 * background job records it, then the run's end. `joined` fires once the
 * join is accepted, so the caller can read the run again for any card
 * recorded before it.
 */
export interface RunEvents {
  joined: () => void;
  card: (card: RegressionCard) => void;
  finished: (end: RunEnd) => void;
}

export interface SessionEvents {
  /** Joined (or joined again): what the session is generating now (brain#114). */
  joined: (working: { running: string | null; queued: string[] }) => void;
  started: (turnRef: string) => void;
  status: (turnRef: string, state: string, detail: { name?: string; ahead?: number; into?: string } | null) => void;
  turn: (turnRef: string) => void;
  settled: (turnRef: string) => void;
  failed: (turnRef: string, reason: string) => void;
  /**
   * The session was made private after the join (sunna/work#3): the
   * server says so and stops the channel, and the channel is left here,
   * so nothing more of it arrives; the page drops what it showed.
   */
  locked?: (reason: string) => void;
}

function storedCursor(residentId: string): number | null {
  try {
    const raw = localStorage.getItem(`${CURSOR_KEY}.${residentId}`);
    return raw ? Number(raw) : null;
  } catch {
    return null;
  }
}

function storeCursor(residentId: string, position: number) {
  try {
    localStorage.setItem(`${CURSOR_KEY}.${residentId}`, String(position));
  } catch {
    // private window or blocked storage: the cursor only saves a refetch
  }
}

// How long a burst of notices is gathered before what it touched is read again.
const COALESCE_MS = 750;

export class Live {
  private socket: Socket | null = null;
  private token = '';
  private stopped = false;
  private resident: Channel | null = null;
  private seen = new Set<number>();

  private readonly queries: QueryClient;
  private markReady: () => void = () => undefined;
  /** Settles once the socket exists; joins asked for earlier wait on it. */
  readonly ready: Promise<void>;

  constructor(queries: QueryClient) {
    this.queries = queries;
    this.ready = new Promise((resolve) => (this.markReady = resolve));
  }

  async start() {
    this.token = (await api.socketToken()).token;
    // A stopped Live says nothing: its socket's close lands after the next
    // subject's socket opened, and would mark that one offline.
    const set = (c: Parameters<ReturnType<typeof useShell.getState>['setConnection']>[0]) => {
      if (!this.stopped) useShell.getState().setConnection(c);
    };
    this.socket = new Socket('/socket', { params: () => ({ token: this.token }) });
    this.socket.onOpen(() => set('connected'));
    this.socket.onError(() => {
      set('offline');
      void this.refreshToken();
    });
    this.socket.onClose(() => set('offline'));
    set('connecting');
    this.socket.connect();
    this.markReady();
  }

  /** The frustration button that does real work: reconnect now, not after the backoff. */
  async reconnect() {
    useShell.getState().setConnection('connecting');
    await this.refreshToken();
    this.socket?.disconnect(() => this.socket?.connect());
  }

  private async refreshToken() {
    try {
      this.token = (await api.socketToken()).token;
    } catch {
      // offline or signed out: the next attempt tries again
    }
  }

  /** Joins a resident's notices, resuming from the last position this device saw. */
  watch(residentId: string) {
    if (!this.socket) return;
    this.resident?.leave();
    this.seen.clear();
    const since = storedCursor(residentId);
    const channel = this.socket.channel(
      `resident:${residentId}`,
      () => (since === null ? {} : { since: useShell.getState().cursor ?? since }),
    );

    // A burst of notices (a turn's every write folds a projection) is
    // coalesced into one invalidation per key, a moment after the burst,
    // and a read already in flight is kept rather than started again:
    // each abandoned read still runs on the server, and on 2026-11-13 a
    // dozen of them held the connection pool while her free time needed
    // it (brain_turn_crashed at 22:31Z).
    const pending = new Map<string, unknown[]>();
    let flush: ReturnType<typeof setTimeout> | null = null;
    const invalidate = () => {
      flush = null;
      const keys = [...pending.values()];
      pending.clear();
      for (const queryKey of keys) void this.queries.invalidateQueries({ queryKey }, { cancelRefetch: false });
    };

    const apply = (notice: Notice) => {
      if (!fresh(this.seen, notice)) return;
      for (const queryKey of keysFor(residentId, notice)) pending.set(JSON.stringify(queryKey), queryKey);
      if (flush === null) flush = setTimeout(invalidate, COALESCE_MS);
      useShell.getState().setCursor(notice.position);
      storeCursor(residentId, notice.position);
    };

    channel.on('notice', (n: Notice) => apply(n));
    // The bell's list, computed by the server once a burst and pushed
    // whole (brain#94): it replaces the read, so no notice reads it again.
    channel.on('needs_you', ({ entries }: { entries: unknown[] }) => {
      this.queries.setQueryData(residentKey(residentId, 'bell'), entries);
    });
    channel.on('notices', ({ notices }: { notices: Notice[] }) => notices.forEach(apply));
    channel.on('reset', ({ position }: { position: number }) => {
      void this.queries.invalidateQueries({ queryKey: residentKey(residentId) });
      useShell.getState().setCursor(position);
      storeCursor(residentId, position);
    });
    channel
      .join()
      .receive('ok', ({ position, build }: { position: number; build?: string | null }) => {
        // The build the server serves (apsu#35): after a deploy the rejoin names another.
        useShell.getState().sawBuild(build);
        // First visit on this device: nothing to replay, start from now.
        if (since === null) {
          useShell.getState().setCursor(position);
          storeCursor(residentId, position);
        }
      });
    this.resident = channel;
  }

  /**
   * Joins a session's stream (spec §5, brain#45) on the same socket:
   * turn_started, status, turn, turn_settled, failed (no deltas: her reply lands whole,
   * the witness, 2026-11-21). Returns a leave function.
   */
  session(residentId: string, key: string, on: SessionEvents): () => void {
    let channel: Channel | null = null;
    let left = false;
    void this.ready.then(() => {
      if (left || !this.socket) return;
      channel = this.join(residentId, key, on);
    });
    return () => {
      left = true;
      channel?.leave();
    };
  }

  private join(residentId: string, key: string, on: SessionEvents): Channel {
    const channel = (this.socket as Socket).channel(`session:${residentId}:${key}`);
    channel.on('turn_started', (p: { turn_ref: string }) => on.started(p.turn_ref));
    channel.on('status', (p: { turn_ref: string; state: string; detail: { name?: string; ahead?: number; into?: string } | null }) =>
      on.status(p.turn_ref, p.state, p.detail),
    );
    channel.on('turn', (p: { turn_ref: string }) => on.turn(p.turn_ref));
    channel.on('turn_settled', (p: { turn_ref: string }) => on.settled(p.turn_ref));
    channel.on('failed', (p: { turn_ref: string; reason: string }) => on.failed(p.turn_ref, p.reason));
    channel.on('locked', (p: { reason: string }) => {
      on.locked?.(p.reason);
      channel.leave();
    });
    // A rejoin after an outage: what landed meanwhile is read again.
    channel.join().receive('ok', (working?: { running?: string | null; queued?: string[] }) => on.joined({ running: working?.running ?? null, queued: working?.queued ?? [] }));
    return channel;
  }

  /**
   * Joins a regression run's channel (eunomia#30) on the same socket,
   * where it once opened a second socket of its own. Grading stays on the
   * HTTP routes. Returns a leave function.
   */
  run(residentId: string, ref: string, on: RunEvents): () => void {
    let channel: Channel | null = null;
    let left = false;
    void this.ready.then(() => {
      if (left || !this.socket) return;
      channel = this.socket.channel(`regression:${residentId}:${ref}`);
      channel.on('card', (p: RegressionCard) => on.card(p));
      channel.on('finished', (p: RunEnd) => on.finished(p));
      channel.join().receive('ok', () => on.joined());
    });
    return () => {
      left = true;
      channel?.leave();
    };
  }

  /**
   * Joins the household's notices (sunna#80, seshat#109) on the same
   * socket: a change to the house queue reads the queue's queries again,
   * and a thread written reads the house's threads (and the document
   * screens' contexts, which name them) again, coalesced as the
   * resident's are. Every page that wants the house live calls this; the
   * one channel is shared and left when the last of them leaves (Phoenix
   * closes a channel joined twice on one socket). Returns a leave function.
   */
  house(householdId: string): () => void {
    let entry = this.houses.get(householdId);
    if (!entry) {
      entry = this.joinHouse(householdId);
      this.houses.set(householdId, entry);
    }
    entry.count += 1;
    const held = entry;
    let left = false;
    return () => {
      if (left) return;
      left = true;
      held.count -= 1;
      if (held.count === 0) {
        held.leave();
        this.houses.delete(householdId);
      }
    };
  }

  private houses = new Map<string, { count: number; leave: () => void }>();

  private joinHouse(householdId: string): { count: number; leave: () => void } {
    let channel: Channel | null = null;
    let left = false;
    let flush: ReturnType<typeof setTimeout> | null = null;
    const pending = new Map<string, unknown[]>();
    // Notices carrying the backlog revision they wrote (apsu#98): read
    // nothing for one the page already holds, checked as the burst
    // flushes, after any arrangement of its own still saving has answered.
    const revised: { revision: string; keys: unknown[][] }[] = [];
    const holds = (revision: string) => this.queries.getQueryData<{ revision?: string }>(HOUSE_BACKLOG)?.revision === revision;
    const invalidate = () => {
      flush = null;
      if (revised.length > 0 && this.queries.isMutating({ mutationKey: HOUSE_ARRANGING }) > 0) {
        flush = setTimeout(invalidate, COALESCE_MS);
        return;
      }
      for (const r of revised.splice(0)) if (!holds(r.revision)) for (const k of r.keys) pending.set(JSON.stringify(k), k);
      const keys = [...pending.values()];
      pending.clear();
      for (const queryKey of keys) {
        // Every bell (the witness, 2026-11-28): the queue's waiting items are on it.
        if (JSON.stringify(queryKey) === JSON.stringify(BELLS)) void this.queries.invalidateQueries({ predicate: (q) => isBell(q.queryKey) }, { cancelRefetch: false });
        else void this.queries.invalidateQueries({ queryKey }, { cancelRefetch: false });
      }
    };
    const want = (keys: unknown[][]) => {
      for (const k of keys) pending.set(JSON.stringify(k), k);
      if (flush === null) flush = setTimeout(invalidate, COALESCE_MS);
    };
    void this.ready.then(() => {
      if (left || !this.socket) return;
      channel = this.socket.channel(`house:${householdId}`);
      channel.on('notice', (n: Notice) => {
        if (n.revision && n.changed) {
          revised.push({ revision: n.revision, keys: houseKeys(n) });
          if (flush === null) flush = setTimeout(invalidate, COALESCE_MS);
        } else want(houseKeys(n));
      });
      // A rejoin after an outage: what moved meanwhile is read again.
      channel.join().receive('ok', (reply?: { build?: string | null }) => {
        useShell.getState().sawBuild(reply?.build);
        want([['household'], unreadKey()]);
      });
    });
    return {
      count: 0,
      leave: () => {
        left = true;
        if (flush !== null) clearTimeout(flush);
        channel?.leave();
      },
    };
  }

  /**
   * Joins a succession's workspace's notices (`workspace:<id>`, brain#145)
   * on the same socket: a write to its repository reads `root`, the
   * space's queries, again, coalesced. Shared by every page that wants it
   * and left with the last of them. The channel refuses anyone off its
   * roster, and a notice names what changed, never its words.
   */
  workspace(workspaceId: string, root: unknown[]): () => void {
    let entry = this.workspaces.get(workspaceId);
    if (!entry) {
      entry = this.joinWorkspace(workspaceId, root);
      this.workspaces.set(workspaceId, entry);
    }
    entry.count += 1;
    const held = entry;
    let left = false;
    return () => {
      if (left) return;
      left = true;
      held.count -= 1;
      if (held.count === 0) {
        held.leave();
        this.workspaces.delete(workspaceId);
      }
    };
  }

  private workspaces = new Map<string, { count: number; leave: () => void }>();

  private joinWorkspace(workspaceId: string, root: unknown[]): { count: number; leave: () => void } {
    let channel: Channel | null = null;
    let left = false;
    let flush: ReturnType<typeof setTimeout> | null = null;
    const want = () => {
      if (flush === null)
        flush = setTimeout(() => {
          flush = null;
          void this.queries.invalidateQueries({ queryKey: root }, { cancelRefetch: false });
        }, COALESCE_MS);
    };
    void this.ready.then(() => {
      if (left || !this.socket) return;
      channel = this.socket.channel(`workspace:${workspaceId}`);
      channel.on('notice', want);
      // A rejoin after an outage: what moved meanwhile is read again.
      channel.join().receive('ok', want);
    });
    return {
      count: 0,
      leave: () => {
        left = true;
        if (flush !== null) clearTimeout(flush);
        channel?.leave();
      },
    };
  }

  stop() {
    this.stopped = true;
    this.resident?.leave();
    this.socket?.disconnect();
  }
}
