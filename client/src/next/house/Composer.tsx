import { useLayoutEffect, useRef, useState, type ReactNode } from 'react';
import { useDraft } from '../state/drafts';
import { CitePlus } from '../shell/picker/CitePlus';
import { Mentions } from './mentions/Mentions';
import type { Where } from './mentions/list';
import type { SendTo } from '../../api/types';
import { sendHint, type Recipient } from './sendTo';
import * as chat from '../chat/chat.css';
import { useAction } from '../state/useAction';
import * as css from './threads.css';


/**
 * The thread composer, one for the house's threads and a succession's
 * step threads (client#18), fixed at the bottom as the chat's is: the
 * box grows with what is written and sends with the round button.
 *
 * Without `recipients` (every household thread) it is the box alone, as
 * the house has always had it. With them (a succession's step thread) a
 * "Send to" dropdown sits above the box: All, the default, starts a
 * round; a resident by name wakes only her, with the words as her turn's
 * message. There is no turn mode and no checkbox: the dropdown and the
 * send button are the whole of it (Andrew, 2026-12-03). The house's
 * threads never show it: sending to one resident is a succession's alone.
 *
 * With `mentions` (where its words post: a house thread, or a task's
 * thread or work document thread) the box offers the mention list
 * (client#62); a succession's threads and a task session pass none. What
 * `send` answers is said under the box, the server's note on a mention
 * that woke nobody among it (client#68).
 */
export function Composer({
  label,
  wordsLabel,
  placeholder,
  sendLabel,
  send,
  keys = [],
  recipients,
  head,
  ready = true,
  aside,
  draft,
  mentions,
}: {
  /** The draft's identity (client#31): what is written stays there until it is sent, whatever is navigated. */
  draft: string;
  /** The form's name, for a screen reader. */
  label: string;
  /** The box's name, for a screen reader. */
  wordsLabel: string;
  /** What the box says while empty; with recipients, it may change with the choice. */
  placeholder: string | ((to: Recipient | null) => string);
  sendLabel: string;
  /** Sends the words, to all or to one; its words, if any, are said under the box. The box clears once it went through. */
  send: (words: string, to: SendTo) => Promise<string | void>;
  /** What to read again after sending. */
  keys?: unknown[][];
  /** The residents a message may go to; absent, there is no Send to. */
  recipients?: Recipient[];
  /** Above the box, inside the form: the house's new thread title. */
  head?: ReactNode;
  /** Whatever else must be filled before it sends (the new thread's title). */
  ready?: boolean;
  /** Beside the refusal line, over the form: the house's way to close a thread. */
  aside?: ReactNode;
  /** Where the words post, for the mention list (client#62); absent, `@` is ordinary text. */
  mentions?: Where;
}) {
  const [words, setWords] = useDraft(draft);
  const [to, setTo] = useState<SendTo>('all');
  const act = useAction(...keys);
  // A recipient chosen and then gone from the list (a judge left) falls back to All.
  const chosen = recipients?.find((r) => r.id === to) ?? null;
  const target: SendTo = chosen ? chosen.id : 'all';
  const sendIt = () =>
    void act.run(() =>
      send(words.trim(), target).then((said) => {
        setWords('');
        return said;
      }),
    );
  const can = words.trim() !== '' && ready && !act.busy;
  // The box grows with what is written, up to its max height, then scrolls, as the chat's does.
  const box = useRef<HTMLTextAreaElement>(null);
  useLayoutEffect(() => {
    const el = box.current;
    if (!el) return;
    el.style.height = 'auto';
    el.style.height = `${el.scrollHeight + (el.offsetHeight - el.clientHeight)}px`;
  }, [words]);
  const hint = typeof placeholder === 'function' ? placeholder(chosen) : placeholder;
  return (
    <>
      {(act.said || aside) && (
        <div className={chat.system} style={{ display: 'flex', gap: 12, justifyContent: 'center', padding: '0 16px' }}>
          {act.said ? <span role="status">{act.said.text}</span> : null}
          {aside}
        </div>
      )}
      <form
        // Only the Send-to stack is styled here: the row below is the composer
        // itself. Styling both made the row a flex item of the form, which
        // shrank it to its content and squeezed the box (2026-12-03).
        className={recipients ? css.composerTo : undefined}
        aria-label={label}
        onSubmit={(e) => {
          e.preventDefault();
          if (can) sendIt();
        }}
      >
        {recipients && (
          <div className={css.sendTo}>
            <label htmlFor="composer-send-to" className={css.sendToLabel}>
              Send to
            </label>
            <select id="composer-send-to" className={css.sendToSelect} value={target} onChange={(e) => setTo(e.target.value)}>
              <option value="all">All</option>
              {recipients.map((r) => (
                <option key={r.id} value={r.id}>
                  {r.role === 'judge' ? `${r.name} (judge)` : r.name}
                </option>
              ))}
            </select>
            <span className={css.sendToHint} aria-live="polite">
              {sendHint(chosen)}
            </span>
          </div>
        )}
        <div className={chat.composer} style={recipients ? { padding: 0 } : undefined}>
          <CitePlus target={box} value={words} onChange={setWords} />
          {mentions && <Mentions target={box} value={words} onChange={setWords} where={mentions} />}
          <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: 6 }}>
            {head}
            {/* In this column the chat input's `flex: 1` would set the height and undo the growing; its width is the column's. */}
            <textarea ref={box} className={chat.input} style={{ flex: 'none' }} rows={1} value={words} onChange={(e) => setWords(e.target.value)} placeholder={hint} aria-label={wordsLabel} />
          </div>
          <button type="submit" className={chat.sendButton} aria-label={sendLabel} disabled={!can}>
            <svg width="18" height="18" viewBox="0 0 24 24" aria-hidden>
              <path d="M5 12h13M13 6l6 6-6 6" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
            </svg>
          </button>
        </div>
      </form>
    </>
  );
}
