import { useQuery } from '@tanstack/react-query';
import { useEffect, useId, useLayoutEffect, useMemo, useRef, useState, type ReactNode, type RefObject } from 'react';
import { createPortal } from 'react-dom';
import { api, type HouseContract } from '../../../api/client';
import { meKey } from '../../state/keys';
import { CONTRACT, taskSessions } from '../keys';
import { queueKey } from '../queueSpace';
import { HOUSE_SPACE } from '../space';
import { spanAt, STALE_MS } from './span';
import { offer, type Member, type OpenTask, type Row, type Sessions, type Where } from './list';
import * as css from './mentions.css';

const ZERO_WIDTH = String.fromCodePoint(0x200b);

/** The caret line's top inside the box, from a mirror of its text and styles. */
function caretTop(el: HTMLTextAreaElement, index: number): number {
  const mirror = document.createElement('div');
  const style = getComputedStyle(el);
  for (const p of ['boxSizing', 'width', 'paddingTop', 'paddingRight', 'paddingBottom', 'paddingLeft', 'borderTopWidth', 'borderLeftWidth', 'fontFamily', 'fontSize', 'fontWeight', 'lineHeight', 'letterSpacing', 'wordSpacing'] as const)
    mirror.style[p] = style[p];
  mirror.style.position = 'absolute';
  mirror.style.visibility = 'hidden';
  mirror.style.whiteSpace = 'pre-wrap';
  mirror.style.overflowWrap = 'break-word';
  mirror.textContent = el.value.slice(0, index);
  const mark = document.createElement('span');
  mark.textContent = ZERO_WIDTH;
  mirror.appendChild(mark);
  document.body.appendChild(mirror);
  const top = mark.offsetTop;
  mirror.remove();
  return top - el.scrollTop;
}

/** The members with their handles (gaia#89), from the contract read. */
const membersOf = (c: HouseContract): Member[] => c.members.map((m) => ({ kind: m.kind, id: m.id, name: m.name, handles: m.handles ?? [] }));

/** The open tasks, from the queue's overview: neither closed nor archived. */
const openTasks = (tasks: { number: number; title: string; opened_at: string; status: string; archived_at: string | null }[]): OpenTask[] =>
  tasks.filter((t) => t.status === 'open' && !t.archived_at).map(({ number, title, opened_at }) => ({ number, title, opened_at }));

/**
 * The mention list on a thread composer's box (client#62 to client#69): as
 * @ and a character are typed it offers what a mention here would reach,
 * each row its text, who and what it does; Tab, Enter while a row is
 * active, or a tap puts the mention and one space in through the input's
 * own setter, once. It only types. A combobox on the box: focus stays
 * there, Up and Down move the active row, and the list sits just above
 * the caret's line. Composed text offers matches but leaves keys to the input
 * method. Paste and tool inserts open nothing. Esc closes it for that @.
 */
export function Mentions({ target, value, onChange, where }: { target: RefObject<HTMLTextAreaElement | null>; value: string; onChange: (text: string) => void; where: Where }) {
  const id = useId();
  // The value as the last keystroke left it: a change from anywhere else (a paste, the picker, a send) opens nothing.
  const [typedValue, setTypedValue] = useState<string | null>(null);
  const [caret, setCaret] = useState(0);
  const [dismissed, setDismissed] = useState<number | null>(null);
  const [chosen, setChosen] = useState<{ key: string; i: number }>({ key: '', i: 0 });
  const [focused, setFocused] = useState(false);
  // Keep listening for live updates after the first focus, even between visits.
  const [started, setStarted] = useState(false);
  const activeRow = useRef<HTMLLIElement>(null);
  const composing = useRef(false);
  const restore = useRef<number | null>(null);
  const [anchor, setAnchor] = useState<{ left: number; top: number; width: number } | null>(null);

  const me = useQuery({ queryKey: meKey(), queryFn: api.me });
  const contract = useQuery({ queryKey: CONTRACT, queryFn: api.householdContract, enabled: started, staleTime: STALE_MS, retry: false });
  const queue = useQuery({ queryKey: queueKey(HOUSE_SPACE), queryFn: () => api.queue(), enabled: started, staleTime: STALE_MS, retry: false });

  const span = typedValue === value && focused ? spanAt(value, caret) : null;
  const typed = span && span.at !== dismissed ? span.typed : null;

  // Another task's sessions are read once its whole number is typed; this task's always, in its threads (client#67).
  const number = typed ? /^[Tt]([0-9]+)(?:-|$)/.exec(typed)?.[1] : undefined;
  const asked = number !== undefined ? Number(number) : null;
  const own = where.kind === 'task' ? where.task : null;
  const ownSessions = useQuery({ queryKey: taskSessions(own ?? 0), queryFn: () => api.householdTaskSessions(own!), enabled: started && own !== null, staleTime: STALE_MS, retry: false });
  const tasks = useMemo(() => (queue.data ? openTasks(queue.data.tasks) : null), [queue.data]);
  const typedOpen = asked !== null && asked !== own && Number.isSafeInteger(asked) && !!tasks?.some((t) => t.number === asked);
  const otherSessions = useQuery({ queryKey: taskSessions(asked ?? 0), queryFn: () => api.householdTaskSessions(asked!), enabled: typedOpen, staleTime: STALE_MS, retry: false });

  const sessions = (n: number): Sessions | null => (n === own ? (ownSessions.data ?? null) : n === asked ? (otherSessions.data ?? null) : null);
  const offered =
    typed === null
      ? null
      : offer(typed, {
          where,
          me: me.data?.account_id ?? null,
          members: contract.data ? membersOf(contract.data) : null,
          tasks,
          sessions,
        });

  const open = !!offered && (offered.rows.length > 0 || offered.lines.length > 0);
  const rows = open ? offered!.rows : [];
  // A new span starts at its first row.
  const spanKey = span ? span.at + '|' + span.typed : '';
  const active = chosen.key === spanKey ? chosen.i : 0;
  const current = rows.length ? Math.min(active, rows.length - 1) : -1;
  const setActive = (i: number) => setChosen({ key: spanKey, i });

  useLayoutEffect(() => {
    activeRow.current?.scrollIntoView?.({ block: 'nearest' });
  }, [current, spanKey, rows.length]);

  const complete = (row: Row) => {
    if (!span) return;
    const insert = '@' + row.insert + ' ';
    const next = value.slice(0, span.at) + insert + value.slice(caret);
    setTypedValue(null);
    // Replacing the composed span can end composition without a compositionend event.
    composing.current = false;
    restore.current = span.at + insert.length;
    onChange(next);
  };

  // The caret goes after the space once the change is committed.
  useEffect(() => {
    const at = restore.current;
    const el = target.current;
    if (at === null || !el || el.value !== value) return;
    restore.current = null;
    if (el.isConnected) {
      el.focus();
      el.setSelectionRange(at, at);
    }
  }, [value, target]);

  // The box's own events: typing, a paste, composition, the caret moving, focus.
  const latest = useRef({ open, rows, current, complete, span, dismissed, started, contract, queue, ownSessions, own, setActive });
  useLayoutEffect(() => {
    latest.current = { open, rows, current, complete, span, dismissed, started, contract, queue, ownSessions, own, setActive };
  });
  useEffect(() => {
    const el = target.current;
    if (!el) return;
    const onInput = (e: Event) => {
      const kind = (e as InputEvent).inputType ?? 'insertText';
      if (kind !== 'insertFromComposition' && /^(insertFrom|insertReplacement|historyUndo|historyRedo)/.test(kind)) {
        setTypedValue(null);
        return;
      }
      const at = el.selectionStart ?? el.value.length;
      setTypedValue(el.value);
      setCaret(at);
      // Esc's choice lasts while that @ does.
      const d = latest.current.dismissed;
      if (d !== null && spanAt(el.value, at)?.at !== d) setDismissed(null);
    };
    const onCaret = () => setCaret(el.selectionStart ?? el.value.length);
    const onStart = () => {
      composing.current = true;
    };
    const onEnd = () => {
      composing.current = false;
    };
    const onKey = (e: KeyboardEvent) => {
      const l = latest.current;
      if (!l.open || e.isComposing || composing.current || e.keyCode === 229) return;
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        if (l.span) setDismissed(l.span.at);
        return;
      }
      if (l.rows.length === 0) return;
      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        e.preventDefault();
        const n = l.rows.length;
        l.setActive((l.current + (e.key === 'ArrowDown' ? 1 : n - 1)) % n);
        return;
      }
      if ((e.key === 'Tab' || e.key === 'Enter') && !e.shiftKey && !e.altKey && !e.ctrlKey && !e.metaKey && l.current >= 0) {
        e.preventDefault();
        e.stopPropagation();
        l.complete(l.rows[l.current]);
      }
    };
    const onFocus = () => {
      setFocused(true);
      // Read again on focus when the copy is over a minute old (client#67).
      const l = latest.current;
      if (!l.started) {
        setStarted(true);
        return;
      }
      const old = (at: number) => Date.now() - at > STALE_MS;
      if (old(l.contract.dataUpdatedAt)) void l.contract.refetch();
      if (old(l.queue.dataUpdatedAt)) void l.queue.refetch();
      if (l.own !== null && old(l.ownSessions.dataUpdatedAt)) void l.ownSessions.refetch();
    };
    const onBlur = () => {
      composing.current = false;
      setFocused(false);
    };
    const on: [string, EventListener][] = [
      ['input', onInput],
      ['keydown', onKey as EventListener],
      ['keyup', onCaret],
      ['click', onCaret],
      ['select', onCaret],
      ['compositionstart', onStart],
      ['compositionend', onEnd],
      ['focus', onFocus],
      ['blur', onBlur],
    ];
    for (const [k, f] of on) el.addEventListener(k, f);
    if (document.activeElement === el) onFocus();
    return () => {
      for (const [k, f] of on) el.removeEventListener(k, f);
    };
  }, [target]);

  // The box is the combobox (client#69).
  const listId = id + '-mentions';
  const optionId = (i: number) => id + '-mention-' + i;
  useEffect(() => {
    const el = target.current;
    if (!el) return;
    el.setAttribute('role', 'combobox');
    el.setAttribute('aria-autocomplete', 'list');
    el.setAttribute('aria-expanded', open ? 'true' : 'false');
    el.setAttribute('aria-controls', listId);
    if (open && current >= 0) el.setAttribute('aria-activedescendant', optionId(current));
    else el.removeAttribute('aria-activedescendant');
  });
  useEffect(() => {
    const el = target.current;
    return () => {
      if (!el) return;
      for (const a of ['role', 'aria-autocomplete', 'aria-expanded', 'aria-controls', 'aria-activedescendant']) el.removeAttribute(a);
    };
  }, [target]);

  // Just above the caret's line, never under a phone's keyboard.
  const at = span?.at ?? null;
  useLayoutEffect(() => {
    const el = target.current;
    if (!open || !el || at === null) return;
    const r = el.getBoundingClientRect();
    setAnchor({ left: r.left, width: r.width, top: r.top + Math.max(0, caretTop(el, at)) });
  }, [open, at, value, target]);

  return createPortal(
    <div
      className={css.list}
      hidden={!open}
      style={open && anchor ? { left: anchor.left, top: anchor.top, width: Math.min(Math.max(anchor.width, 260), 460) } : undefined}
      // Pressing a row keeps the box's focus.
      onPointerDown={(e) => e.preventDefault()}
      onMouseDown={(e) => e.preventDefault()}
    >
      <ul id={listId} role="listbox" aria-label="Mentions" className={css.rows}>
        {rows.map((row, i) => (
          <li ref={i === current ? activeRow : null} key={row.insert + '|' + row.who} id={optionId(i)} role="option" aria-selected={i === current} className={i === current ? css.rowActive : css.row} onMouseEnter={() => setActive(i)} onClick={() => complete(row)}>
            <span className={css.insert}>@{row.insert}</span>
            <span className={css.who}>{row.who}</span>
            <span className={css.does}>
              {row.does}
              {row.also ? ' · ' + row.also : ''}
            </span>
          </li>
        ))}
      </ul>
      <div role="status" aria-live="polite" className={css.lines}>
        {open && offered!.lines.map((l) => <p key={l}>{l}</p>)}
      </div>
    </div>,
    document.body,
  );
}

/**
 * A box drawn by its own screen (the Charter's vote words and ballot Why,
 * the document sheet's reply) with the mention list on it: the box is the
 * one text area inside.
 */
export function WithMentions({ children, ...rest }: Omit<Parameters<typeof Mentions>[0], 'target'> & { children: ReactNode }) {
  const wrap = useRef<HTMLDivElement>(null);
  const target = useMemo<RefObject<HTMLTextAreaElement | null>>(
    () => ({
      get current() {
        return wrap.current?.querySelector('textarea') ?? null;
      },
    }),
    [],
  );
  return (
    <div ref={wrap} style={{ display: 'contents' }}>
      {children}
      <Mentions target={target} {...rest} />
    </div>
  );
}
