import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useRef, useState } from 'react';
import { api, RequestFailed } from '../../api/client';
import type { PasteRequest } from '../../api/types';
import type { Citation } from '../chat/cite';
import { PUSHED_FALLBACK_MS } from '../live/notices';
import { ScrollArea } from '../shell/ScrollArea';
import { useMe } from '../shell/serverName';
import { draftKey, useDraft, useDrafts } from '../state/drafts';
import { useSubject } from '../state/resident';
import { Conversation } from './Conversation';
import { recordsKey } from './keys';
import { announcement, batchCount, nowWritten, refusal, type Refusal } from './message';
import * as css from './records.css';

const folder = 'human-correspondence';

/** Keep every field and its submission together through navigation and a lost answer (client#31, client#190). */
export function AddMessage({ residentId, onCite, onBack }: { residentId: string; onCite: (c: Citation) => void; onBack: () => void }) {
  const { name } = useSubject();
  const witness = useMe().data?.name;
  const queries = useQueryClient();
  const library = useQuery({ queryKey: recordsKey(residentId, 'library'), queryFn: () => api.library(residentId) });
  const hasKind = library.data?.kinds.some((k) => k.kind === folder);
  const conversations = (library.data?.documents ?? []).filter((d) => d.kind === folder);
  const key = draftKey(residentId, 'paste');
  // Defaults after a success live only for this visit. A submitted draft
  // saves its actual values, even if they still equal those defaults.
  const [last, setLast] = useState(() => ({ path: '', from: '', written: nowWritten() }));
  const [target, setTarget, clearTarget] = useDraft(draftKey(key, 'target'), last.path);
  const [withWhom, setWith, clearWith] = useDraft(draftKey(key, 'with'));
  const [title, setTitle, clearTitle] = useDraft(draftKey(key, 'title'));
  const [from, setFrom, clearFrom] = useDraft(draftKey(key, 'from'), last.from);
  const [written, setWritten, clearWritten] = useDraft(draftKey(key, 'written'), last.written);
  const [link, setLink, clearLink] = useDraft(draftKey(key, 'link'));
  const [text, setText, clearText] = useDraft(key);
  const [submission, setSubmission, clearSubmission] = useDraft(draftKey(key, 'submission'));
  const [dismissed, setDismissed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<Refusal>();
  const [added, setAdded] = useState('');
  const sending = useRef(false);
  const words = useRef<HTMLTextAreaElement>(null);
  const time = useRef<HTMLInputElement>(null);
  const problem = useRef<HTMLParagraphElement>(null);

  const read = useQuery({
    queryKey: recordsKey(residentId, 'doc', target),
    queryFn: () => api.document(residentId, target),
    enabled: !!target,
    refetchInterval: PUSHED_FALLBACK_MS,
    retry: (n, e) => n < 4 && e instanceof RequestFailed && e.status === 404,
    retryDelay: 600,
  });
  const other = read.data?.content.match(/^# [^\n]+\n\nWith (.+)\.\n/)?.[1] ?? (!target ? withWhom.trim().replace(/\s+/g, ' ') : '');
  const count = dismissed ? 0 : batchCount(text);
  const ready = hasKind && (target || withWhom.trim()) && from.trim() && written.trim() && text.trim();

  useEffect(() => {
    if (notice) problem.current?.focus();
    if (added) {
      time.current?.select();
      words.current?.focus();
    }
  }, [notice, added]);

  function edit(set: (s: string) => void, value: string) {
    clearSubmission();
    setNotice(undefined);
    setAdded('');
    set(value);
    // A draft started in the loop also needs its unchanged defaults if
    // the witness navigates away before pressing Add.
    const { drafts, put } = useDrafts.getState();
    for (const [field, initial] of [['target', last.path], ['from', last.from], ['written', last.written]]) {
      const fieldKey = draftKey(key, field);
      if (initial && drafts[fieldKey] === undefined) put(fieldKey, initial);
    }
  }

  async function send(request: PasteRequest) {
    if (sending.current) return;
    sending.current = true;
    setBusy(true);
    setNotice(undefined);
    setAdded('');
    setSubmission(request.submission);
    if (request.path) useDrafts.getState().put(draftKey(key, 'target'), request.path);
    try {
      const result = await api.paste(residentId, request);
      void queries.invalidateQueries({ queryKey: recordsKey(residentId) });
      if (useDrafts.getState().drafts[draftKey(key, 'submission')] !== request.submission) return;
      clearSubmission();
      clearTitle();
      clearLink();
      clearText();
      clearTarget();
      clearFrom();
      clearWritten();
      clearWith();
      setLast({ path: result.path, from: result.section.from === witness ? other : witness ?? '', written: request.written_at });
      setDismissed(false);
      setAdded(announcement(result));
    } catch (e) {
      setNotice(refusal(e, request));
    } finally {
      sending.current = false;
      setBusy(false);
    }
  }

  function add(path = target) {
    if (!ready || sending.current || notice?.duplicate || notice?.taken && !path) return;
    void send({
      ...(path ? { path } : { with: withWhom, title }),
      from, text, written_at: written.trim(), link,
      submission: submission || crypto.randomUUID(),
    });
  }

  return (
    <ScrollArea label="Add a message">
      <div className={css.viewer} onKeyDown={(e) => {
        if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) {
          e.preventDefault();
          add();
        }
      }}>
        <button type="button" className={css.back} onClick={onBack}>‹ Records</button>
        <h1 className={css.title}>Add a message</h1>
        <p className={css.note}>Add one message at a time. {name} can read the conversation in {folder}/.</p>
        {library.isPending && <p className={css.note}>Reading…</p>}
        {library.isError && <p className={css.note}>The conversations couldn’t be read.</p>}
        {library.isSuccess && !hasKind && <p className={css.note}>{name} has no {folder} folder yet. She makes it as a kind of hers.</p>}
        <label className={css.messageField}>Conversation
          <select disabled={busy} className={css.inputStacked} value={target} onChange={(e) => edit(setTarget, e.target.value)}>
            <option value="">A new conversation</option>
            {target && !conversations.some((d) => d.path === target) && <option value={target}>{target}</option>}
            {conversations.map((d) => <option key={d.path} value={d.path}>{d.title || d.path.slice(folder.length + 1)}</option>)}
          </select>
        </label>
        {!target && <>
          <label className={css.messageField}>With whom
            <input disabled={busy} className={css.inputStacked} value={withWhom} onChange={(e) => edit(setWith, e.target.value)} />
          </label>
          <label className={css.messageField}>Title
            <input disabled={busy} className={css.inputStacked} value={title} onChange={(e) => edit(setTitle, e.target.value)} placeholder="Optional" />
          </label>
        </>}
        <label className={css.messageField}>From
          <input disabled={busy} className={css.inputStacked} value={from} onChange={(e) => edit(setFrom, e.target.value)} />
        </label>
        <label htmlFor="written" className={css.messageField}>Written</label>
        <div className={css.restore}>
          <input disabled={busy} id="written" ref={time} className={css.input} value={written} onChange={(e) => edit(setWritten, e.target.value)} onFocus={(e) => e.target.select()} placeholder="2026-12-14T09:05-08:00" />
          <button type="button" className={css.quiet} disabled={busy} onClick={() => edit(setWritten, nowWritten())}>Now</button>
        </div>
        <label className={css.messageField}>Link
          <input disabled={busy} className={css.inputStacked} value={link} onChange={(e) => edit(setLink, e.target.value)} placeholder="Optional" />
        </label>
        <label className={css.messageField}>Message
          <textarea disabled={busy} ref={words} className={css.editor} value={text} onChange={(e) => {
            edit(setText, e.target.value);
            setDismissed(false);
          }} />
        </label>
        <div className={css.addMessage}>
          {count >= 2 && <div className={css.restore}>
            <span className={css.note}>This looks like several messages (about {count}). Add the first one, then the next.</span>
            <button type="button" className={css.quiet} disabled={busy} onClick={() => setDismissed(true)}>It's really one</button>
          </div>}
          {notice && <p ref={problem} role="alert" tabIndex={-1} className={css.note}>{notice.message}</p>}
          <div className={css.restore}>
            {notice?.duplicate && <>
              <button type="button" className={css.action} onClick={() => notice.duplicate && void send({ ...notice.duplicate, confirm_duplicate: true })}>Add anyway</button>
              <button type="button" className={css.quiet} onClick={() => setNotice(undefined)}>Cancel</button>
            </>}
            {notice?.taken && <button type="button" className={css.action} onClick={() => {
              if (!notice.taken) return;
              setTarget(notice.taken);
              add(notice.taken);
            }}>Add to it</button>}
            <button type="button" className={css.action} aria-busy={busy} disabled={!ready || busy || !!notice?.duplicate || !!notice?.taken} onClick={() => add()}>
              {busy ? 'Adding…' : 'Add'}
            </button>
            <span role="status" aria-live="polite" className={css.note}>{added}</span>
          </div>
        </div>
        {target && read.data && <Conversation text={read.data.content} onCite={onCite} />}
      </div>
    </ScrollArea>
  );
}
