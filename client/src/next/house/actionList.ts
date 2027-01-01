import { useState } from 'react';
import type { QueueAction, QueueActivity, QueueTaskPage } from '../../api/types';
import { actName, nameOf, type Names } from './queueText';

/**
 * The server's list of what the viewer may do (sunna/queue#22, client#53).
 * The four pages that show it (the task's, the activity's, a question's
 * and the document screen's review controls) render exactly what it
 * gives: an action it leaves out is absent, a disabled one is shown
 * aria-disabled and focusable with its reasons, in the server's words,
 * under the buttons. With no list on the read the page shows no actions
 * and says so. Wording, order and whether a required field is empty are
 * the client's; nothing else is.
 */
export type ActionList = QueueAction[] | null | undefined;

/** What a page says in place of its actions when the read carries no list. */
export const NO_ACTIONS = 'Actions are not available right now.';

/** One action of a list, by its name (and, for Stop waiting, the task it stops waiting on). */
export const actionOf = (list: ActionList, name: string, on?: number): QueueAction | undefined =>
  list?.find((a) => a.action === name && (on === undefined || a.on === on));

/** A step's list on a task page, [] for a step the list names nothing on; null when the read carries no list at all. */
export const stepList = (page: Pick<QueueTaskPage, 'actions'>, actId: string): QueueAction[] | null => (page.actions ? (page.actions.steps[actId] ?? []) : null);

/** The task's own list; null when the read carries none. */
export const taskList = (page: Pick<QueueTaskPage, 'actions'>): QueueAction[] | null => (page.actions ? page.actions.task : null);

/** A question's list, by its citation; null when the read carries none. */
export const questionList = (page: Pick<QueueTaskPage, 'actions'>, citation: string): QueueAction[] | null => (page.actions ? (page.actions.questions[citation] ?? []) : null);

/** The words a confirm button says while a required input is empty (client#53). */
export function missingWords(need: string): string {
  switch (need) {
    case 'note':
    case 'reason':
      return 'Say why first';
    case 'assignee':
      return 'Choose someone else first';
    case 'artifact':
      return 'Give the pull request first';
    case 'answer':
      return 'Write the answer first';
    case 'question':
      return 'Write the question first';
    case 'task':
      return 'Choose a task first';
    case 'answerer':
      return 'Choose who answers first';
    case 'decision':
      return 'Write the decision first';
    case 'lean':
      return 'Give your lean first';
    case 'the revision':
      return 'The revision could not be read';
    default:
      return `Fill in the ${need} first`;
  }
}

/** The first required input left empty, by the action's needs and what the form holds; null when none is. */
export function firstMissing(needs: string[], filled: Record<string, string | undefined>): string | null {
  return needs.find((n) => n in filled && !(filled[n] ?? '').trim()) ?? null;
}

/** The reasons under a block's buttons: each disabled action's, once each in the server's words, in list order, with the ids its buttons point to. */
export function reasonLines(prefix: string, actions: QueueAction[]): { lines: { id: string; words: string }[]; of: (a: QueueAction) => string | undefined } {
  const lines: { id: string; words: string }[] = [];
  const ids = new Map<QueueAction, string[]>();
  for (const a of actions) {
    if (a.enabled) continue;
    const mine: string[] = [];
    for (const r of a.reasons) {
      let line = lines.find((l) => l.words === r.words);
      if (!line) {
        line = { id: `${prefix}-reason-${lines.length}`, words: r.words };
        lines.push(line);
      }
      mine.push(line.id);
    }
    ids.set(a, mine);
  }
  return { lines, of: (a) => (ids.get(a)?.length ? ids.get(a)!.join(' ') : undefined) };
}

/** Which of a row's actions is open, one at a time. */
export function useOpenAction() {
  const [open, setOpen] = useState<string | null>(null);
  return { open, toggle: (name: string) => setOpen((o) => (o === name ? null : name)), close: () => setOpen(null), set: setOpen };
}

/** Where a coder's step stands between its resident and it (sunna#117), or null. */
export function handoffLine(a: QueueActivity, names: Names): string | null {
  if (!a.assignee.startsWith('coder:') || a.view !== 'ready') return null;
  const hers = nameOf(names, `resident:${a.assignee.slice('coder:'.length)}`);
  // Past its class's cap it waits for a slot: no handoff until one frees (sunna#215).
  if (a.slot_wait) {
    const holders = a.slot_wait.holders ?? [];
    const occupied = holders.length ? ` Steps holding slots in this queue: ${holders.join(', ')}.` : '';
    return `${a.slot_wait.words[0].toUpperCase()}${a.slot_wait.words.slice(1)}. ${hers}'s line hands it over once a ${a.slot_wait.class} slot frees.${occupied}`;
  }
  if (a.scheduling_hold) return a.scheduling_hold;
  return a.handed_off ? `${hers} has handed it over; it waits on her coder to take it.` : `Waiting on ${hers} to hand it to her coder, in a run of her work line.`;
}

/** Why nothing is open, in a line (client#52). */
export function nothingOpen(task: QueueTaskPage['task']): string {
  if (task.archived_at) return 'Nothing is open: the task is archived';
  if (task.status === 'dropped') return 'Nothing is open: the task is dropped';
  return 'Nothing is open: the task is complete';
}

/** Whether the viewer has any action in the Now panel: where focus lands on load. */
export function hasNowAction(page: QueueTaskPage): boolean {
  if (!page.actions) return false;
  const open = page.task.status === 'open' && page.task.open_layer != null ? (page.layers[page.task.open_layer] ?? []) : (page.layers[page.layers.length - 1] ?? []);
  return open.some((a) => (page.actions?.steps[a.act_id] ?? []).length > 0);
}

/** How many layers show after the open one before the rest fold (client#52). */
export const LAYERS_AFTER_OPEN = 4;

/** A run of layer numbers: "10", or "1–4". */
export const layerRange = (from: number, to: number) => (from === to ? `${from}` : `${from}–${to}`);

/** A step's state in a word; a waived review is done, never approved (sunna#180): it says waived. */
export const stepView = (a: Pick<QueueActivity, 'view' | 'waived_by'>) => (a.view === 'done' && a.waived_by ? 'waived' : a.view);

/** A step's line in the compact list: id, verb, name, holder, state, and gate on a review that is one. */
export function layerLineWords(a: QueueActivity, names: Names): string {
  return [a.act_id, a.type, actName(a), nameOf(names, a.assignee), stepView(a), ...(a.type === 'review' && a.gated ? ['gate'] : [])].join(' · ');
}

