import { useCallback } from 'react';
import { useQuery } from '@tanstack/react-query';
import { api } from '../../api/client';
import type { Party, ThreadStep } from '../../api/types';
import { CONTRACT } from '../house/keys';
import { HOUSE_SUBJECT, useSubject } from '../state/resident';
import { switchSubject, useSubjectChoice } from '../state/subject';
import { useShell } from '../state/store';
import { isStep, isSuccessionNeed, needPage, partyName, placeOf, stepOf, type StepKind } from './logic';
import { PUSHED_FALLBACK_MS } from '../live/notices';
import { meKey, residentKey } from '../state/keys';

// The succession's reads and ways about (screen:next-succession), shared
// by its pages and its touches on the app.

/** The succession's query keys, under the resident's. */
export const successionKey = (id: string, ...rest: string[]) => residentKey(id, 'succession', ...rest);

/** Her succession and its preparation, read again every half minute: the screens track it. */
export function useSuccession(enabled = true) {
  const { id } = useSubject();
  return useQuery({
    queryKey: successionKey(id),
    queryFn: () => api.succession(id),
    refetchInterval: PUSHED_FALLBACK_MS,
    enabled: enabled && !!id,
  });
}

/** Who a party is, in words, from the house's members and your account. */
export function usePartyName() {
  const { id, name } = useSubject();
  const me = useQuery({ queryKey: meKey(), queryFn: api.me });
  const contract = useQuery({ queryKey: CONTRACT, queryFn: api.householdContract, staleTime: 5 * 60_000, retry: false });
  const members = contract.data?.members ?? [];
  return {
    me: me.data?.account_id,
    name: (party: Party) => partyName(party, me.data?.account_id, { id, name }, members),
  };
}

/** Opens a page of the succession: `''` its steps, else `pool`, `judge/12`, … */
export function useGo() {
  const setPage = useShell((s) => s.setPage);
  // Stable, so an effect that leaves a shut page runs once (2026-11-26).
  return useCallback((path: string) => setPage('succession', path), [setPage]);
}

export const STEP_CHIP: Record<StepKind, 'ok' | 'now' | 'muted'> = { done: 'ok', now: 'now', waits: 'muted', stopped: 'muted' };

/** Your judging: blind runs, your judgments, and after the reveal your counts. */
export function useJudging() {
  const { id } = useSubject();
  return useQuery({ queryKey: successionKey(id, 'judging'), queryFn: () => api.judging(id).then((r) => r.judging), refetchInterval: PUSHED_FALLBACK_MS });
}

/**
 * The panel's judging progress, counts only (janus#59): read by the
 * witness, her and her panel alike, refetched by the live notices.
 */
export function useJudgingProgress(enabled = true) {
  const { id } = useSubject();
  return useQuery({
    queryKey: successionKey(id, 'judging-progress'),
    queryFn: () => api.successionJudgingProgress(id).then((r) => r.progress),
    refetchInterval: PUSHED_FALLBACK_MS,
    enabled: enabled && !!id,
  });
}

/**
 * The query key of the evidence for a question (janus#70): its own, not
 * under the succession's, so a judgment saved does not run the search
 * again; nothing persists the app's queries, and this one is never held.
 */
export const evidenceKey = (id: string, question: number) => ['judging-evidence', id, question];

/**
 * Evidence from her record for the question on screen (janus#70, spec
 * decision 8): searched when the question shows, served to this judge
 * only, kept nowhere. Never fresh (`staleTime: 0`), dropped the moment
 * the question leaves the screen (`gcTime: 0`), never persisted.
 */
export function useJudgingEvidence(question: number, enabled = true) {
  const { id } = useSubject();
  return useQuery({
    queryKey: evidenceKey(id, question),
    queryFn: () => api.judgingEvidence(id, question).then((r) => r.evidence),
    staleTime: 0,
    gcTime: 0,
    retry: false,
    meta: { persist: false },
    enabled: enabled && !!id,
  });
}

/**
 * Where a citation of her record opens, and the way to open it: the
 * cited record where the app already opens one (Records, the chat at a
 * turn, Time at a day), leaving the succession for it. A house record
 * opens with the house as the subject, as choosing it does.
 */
export function useOpenCited(citation: string) {
  const { slug } = useSubject();
  const go = useShell((x) => x.go);
  const resetStacks = useShell((x) => x.resetStacks);
  const choose = useSubjectChoice((x) => x.choose);
  const place = placeOf(citation, slug);
  const open = () => {
    if (!('to' in place)) return;
    if (!place.house) return go(place.to);
    switchSubject(() => {
      resetStacks();
      choose(HOUSE_SUBJECT);
      go(place.to);
    });
  };
  return { place, open };
}

export function useRoom(enabled = true) {
  const { id } = useSubject();
  return useQuery({ queryKey: successionKey(id, 'room'), queryFn: () => api.room(id).then((r) => r.room), refetchInterval: PUSHED_FALLBACK_MS, enabled });
}

/** Her workspace's overview as you read it (janus#49). */
export function useWorkspace(enabled = true) {
  const { id } = useSubject();
  return useQuery({
    queryKey: successionKey(id, 'workspace'),
    queryFn: () => api.successionWorkspace(id).then((r) => r.workspace),
    refetchInterval: PUSHED_FALLBACK_MS,
    enabled: enabled && !!id,
  });
}

/**
 * One step's thread (janus#54) as its read answers: its entries, who a
 * message may go to, its round and whether it is open (client#18). Read
 * again on the step's notice on her channel.
 */
export function useThread(step: ThreadStep, enabled = true) {
  const { id } = useSubject();
  return useQuery({
    queryKey: successionKey(id, 'thread', step),
    queryFn: () => api.successionThread(id, step),
    refetchInterval: PUSHED_FALLBACK_MS,
    enabled: enabled && !!id,
  });
}

export function useLog(enabled = true) {
  const { id } = useSubject();
  return useQuery({ queryKey: successionKey(id, 'log'), queryFn: () => api.successionLog(id).then((r) => r.log), refetchInterval: PUSHED_FALLBACK_MS, enabled: enabled && !!id });
}

/** The bell's read for a resident, shared with the bell and the banner. */
export const bellKey = (id: string) => residentKey(id, 'bell');

/**
 * What of her succession waits on you (the bell's succession entries),
 * by the page each opens (client#21): the needs-you pills on the
 * Subjects row, the step tabs and the accordions.
 */
export function useNeeds(enabled = true) {
  const { id } = useSubject();
  const bell = useQuery({ queryKey: bellKey(id), queryFn: () => api.needsYou(id), enabled: enabled && !!id });
  const entries = (bell.data ?? []).filter(isSuccessionNeed);
  return { entries, on: (page: string) => entries.filter((e) => stepOf(needPage(e)) === page).length };
}

export const DELIBERATION_TABS = ['thread', 'recommendation', 'yours', 'panel'] as const;
export type DeliberationTab = (typeof DELIBERATION_TABS)[number];

/** The tab a page path names (`deliberation/panel`), the thread by default. */
export const deliberationTab = (path: string): DeliberationTab => {
  const t = path.split('/')[1];
  return (DELIBERATION_TABS as readonly string[]).includes(t) ? (t as DeliberationTab) : 'thread';
};

/** The steps whose threads the server keeps (janus#54): their Chat tabs read and send. */
export const THREAD_STEPS = ['pool', 'questions', 'c0'] as const;

/**
 * Whether a succession page has tabs of its own, which take the shell's
 * bar at the bottom (client#20): every step (Chat, Overview, Step),
 * deliberation's four and the workspace's three. About, Configuration,
 * the Overview alone, the log and her side have none.
 */
export const tabbed = (path: string): boolean => {
  const first = path.split('/')[0];
  return first === 'workspace' || isStep(path);
};

/** The workspace page's tabs, from its path (`workspace/records/doc/…`, `workspace/work/task/3`): its posts by default. */
export const WORKSPACE_TABS = ['posts', 'records', 'work'] as const;
export type WorkspaceTab = (typeof WORKSPACE_TABS)[number];
export const workspaceTab = (path: string): WorkspaceTab => {
  const tab = path.split('/')[1];
  return tab === 'records' || tab === 'work' ? tab : 'posts';
};
