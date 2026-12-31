import { CopyCitation } from '../shell/CopyCitation';
import { draftKey, useDraft, useDrafts } from '../state/drafts';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { api } from '../../api/client';
import type { NeedsYouEntry } from '../../api/types';
import { useTabHref } from '../state/nav';
import { useSubject } from '../state/resident';
import { useShell } from '../state/store';
import * as css from './inbox.css';
import { mailKey } from './keys';
import { soulKey } from '../soul/keys';
import { residentKey } from '../state/keys';
import { useAction } from '../state/useAction';

// The bell answers in place (screens/next-mail.md): an ask, a reply she
// drafted, a reply approved and waiting to be sent, a piece for review or
// for publishing, a plugin slot change she proposed (brain#68; the witness,
// 2026-11-18, finding no way to accept a proposal from the bell). Every
// decision carries a note, which she reads first (agathos-daimon#35,
// xenia#13, seshat#42, seshat/library#12).

/** Whether the bell can answer this entry where it stands. */
export const answersInPlace = (kind: NeedsYouEntry['kind']) =>
  kind === 'ask' || kind === 'reply_to_approve' || kind === 'reply_to_send' || kind === 'piece_to_review' || kind === 'piece_not_drafted' || kind === 'piece_to_publish' || kind === 'plugin_proposal';

/** What was decided, for the bell to keep showing once the item is answered. */
export interface Answered {
  word: string;
  yes: boolean;
  note: string;
}

type OnAnswered = (a: Answered) => void;

/** An answer that went through: told, its notes' drafts forgotten (client#31), the bell and mail read again. */
function useDone(onAnswered?: OnAnswered, ...drafts: string[]) {
  const qc = useQueryClient();
  const { id } = useSubject();
  return (a: Answered) => {
    for (const key of drafts) useDrafts.getState().put(key, null);
    onAnswered?.(a);
    void qc.invalidateQueries({ queryKey: residentKey(id, 'bell') });
    void qc.invalidateQueries({ queryKey: mailKey(id) });
  };
}

export function Answer({ entry, onAnswered }: { entry: NeedsYouEntry; onAnswered?: OnAnswered }) {
  switch (entry.kind) {
    case 'ask':
      return <AskAnswer number={Number(entry.ref)} onAnswered={onAnswered} />;
    case 'reply_to_approve':
    case 'reply_to_send':
      return <ReplyAnswer number={Number(entry.ref)} onAnswered={onAnswered} />;
    case 'piece_to_review':
    case 'piece_not_drafted':
    case 'piece_to_publish':
      return <PieceAnswer path={String(entry.ref)} onAnswered={onAnswered} />;
    case 'plugin_proposal':
      return <PluginAnswer number={Number(entry.ref)} onAnswered={onAnswered} />;
    default:
      return null;
  }
}

const ASK_WORDS = { approve: 'APPROVED', decline: 'DECLINED', noted: 'NOTED' } as const;

function AskAnswer({ number, onAnswered }: { number: number; onAnswered?: OnAnswered }) {
  const { id, name } = useSubject();
  const done = useDone(onAnswered, draftKey(id, 'bell', 'ask', number));
  const asks = useQuery({ queryKey: mailKey(id, 'asks'), queryFn: () => api.asks(id) });
  const ask = asks.data?.find((a) => a.number === number);
  const [note, setNote] = useDraft(draftKey(id, 'bell', 'ask', number));
  const answer = useAction();
  const answerIt = (decision: 'approve' | 'decline' | 'noted') =>
    void answer.run(() => api.answerAsk(id, number, decision, note.trim()).then(() => done({ word: ASK_WORDS[decision], yes: decision !== 'decline', note: note.trim() })));
  if (!ask) return asks.isPending ? <p className={css.note}>Opening the ask…</p> : null;
  const ready = note.trim() !== '' && !answer.busy;
  return (
    <div className={css.panel}>
      <p className={css.text}>
        {ask.kind === 'act' ? 'May I: ' : 'A tool: '}
        {ask.subject}
      </p>
      <p className={css.note}>Why: {ask.why}</p>
      {ask.kind === 'tool' && <p className={css.note}>Noting it grants nothing; it records that you read it.</p>}
      <input id={`ask-note-${number}`} className={css.input} value={note} onChange={(e) => setNote(e.target.value)} placeholder={`Your note to ${name} (needed)`} aria-label={`Your note to ${name}`} />
      <div className={css.row}>
        {ask.kind === 'act' ? (
          <>
            <button type="button" className={css.primary} disabled={!ready} onClick={() => answerIt('approve')}>
              Approve
            </button>
            <button type="button" className={css.quiet} disabled={!ready} onClick={() => answerIt('decline')}>
              Decline
            </button>
          </>
        ) : (
          <button type="button" className={css.primary} disabled={!ready} onClick={() => answerIt('noted')}>
            Noted
          </button>
        )}
      </div>
      {answer.said && <p className={css.said}>{answer.said.text}</p>}
    </div>
  );
}

/** A plugin slot change she proposed (brain#68): agree or decline, with a note, as the Plugins page does. */
function PluginAnswer({ number, onAnswered }: { number: number; onAnswered?: OnAnswered }) {
  const { id, name } = useSubject();
  const done = useDone(onAnswered, draftKey(id, 'bell', 'plugin', number));
  const plugins = useQuery({ queryKey: soulKey(id, 'plugins'), queryFn: () => api.plugins(id) });
  const proposal = plugins.data?.proposals.find((p) => p.number === number);
  const [note, setNote] = useDraft(draftKey(id, 'bell', 'plugin', number));
  const answer = useAction(soulKey(id, 'plugins'));
  const answerIt = (agree: boolean) =>
    void answer.run(() => api.answerPlugin(id, number, agree, note.trim()).then(() => done({ word: agree ? 'AGREED' : 'DECLINED', yes: agree, note: note.trim() })));
  if (!proposal) return plugins.isPending ? <p className={css.note}>Opening the proposal…</p> : null;
  const ready = note.trim() !== '' && !answer.busy;
  return (
    <div className={css.panel}>
      <p className={css.text}>
        {name} proposes: {proposal.change} {proposal.key}
      </p>
      {proposal.note && <p className={css.note}>Why: {proposal.note}</p>}
      <input id={`plugin-note-${number}`} className={css.input} value={note} onChange={(e) => setNote(e.target.value)} placeholder={`Your note to ${name} (needed)`} aria-label={`Your note to ${name}`} />
      <div className={css.row}>
        <button type="button" className={css.primary} disabled={!ready} onClick={() => answerIt(true)}>
          Agree
        </button>
        <button type="button" className={css.quiet} disabled={!ready} onClick={() => answerIt(false)}>
          Decline
        </button>
      </div>
      {answer.said && <p className={css.said}>{answer.said.text}</p>}
    </div>
  );
}

function ReplyAnswer({ number, onAnswered }: { number: number; onAnswered?: OnAnswered }) {
  const { id, name } = useSubject();
  const done = useDone(onAnswered, draftKey(id, 'bell', 'reply', number), draftKey(id, 'bell', 'reply', number, 'url'));
  const replies = useQuery({ queryKey: mailKey(id, 'replies'), queryFn: () => api.replies(id) });
  const reply = replies.data?.find((r) => r.number === number);
  const [note, setNote] = useDraft(draftKey(id, 'bell', 'reply', number));
  const [url, setUrl] = useDraft(draftKey(id, 'bell', 'reply', number, 'url'));
  // Deciding and marking sent are one action: the line under them is the last one's refusal.
  const act = useAction();
  const decide = (approve: boolean) =>
    void act.run(() => api.decideReply(id, number, approve, note.trim()).then(() => done({ word: approve ? 'APPROVED TO SEND' : 'DECLINED', yes: approve, note: note.trim() })));
  const sent = () => void act.run(() => api.markSent(id, number, url.trim() || null).then(() => done({ word: 'MARKED SENT', yes: true, note: url.trim() })));
  if (!reply) return replies.isPending ? <p className={css.note}>Opening the reply…</p> : null;
  return (
    <div className={css.panel}>
      <p className={css.meta}>
        On {reply.platform} from {reply.account} to {reply.to}
        {reply.in_reply_to ? ` · answering message #${reply.in_reply_to}` : ''}
      </p>
      <CopyCitation header kind="reply_draft" target={reply.number} />
      <p className={css.text}>{reply.text}</p>
      {reply.state === 'drafted' ? (
        <>
          <input id={`reply-note-${number}`} className={css.input} value={note} onChange={(e) => setNote(e.target.value)} placeholder={`Your note to ${name} (needed)`} aria-label={`Your note to ${name}`} />
          <div className={css.row}>
            <button type="button" className={css.primary} disabled={!note.trim() || act.busy} onClick={() => decide(true)}>
              Approve to send
            </button>
            <button type="button" className={css.quiet} disabled={!note.trim() || act.busy} onClick={() => decide(false)}>
              Decline
            </button>
          </div>
        </>
      ) : reply.state === 'approved' ? (
        <>
          <p className={css.note}>Approved. Send it where it goes, then say so here.</p>
          <div className={css.row}>
            <input id={`reply-url-${number}`} className={css.input} value={url} onChange={(e) => setUrl(e.target.value)} placeholder="Where it is now (optional)" aria-label="Where it is now" />
            <button type="button" className={css.primary} disabled={act.busy} onClick={sent}>
              I sent it
            </button>
          </div>
        </>
      ) : (
        <p className={css.note}>This reply is {reply.state}.</p>
      )}
      {act.said && <p className={css.said}>{act.said.text}</p>}
    </div>
  );
}

function PieceAnswer({ path, onAnswered }: { path: string; onAnswered?: OnAnswered }) {
  const { id, name } = useSubject();
  const linkTo = useTabHref();
  const done = useDone(onAnswered, draftKey(id, 'bell', 'piece', path));
  const setOverlay = useShell((s) => s.setOverlay);
  const pieces = useQuery({ queryKey: mailKey(id, 'pieces'), queryFn: () => api.pieces(id) });
  const failed = pieces.data?.not_drafted.find((p) => p.path === path);
  const review = pieces.data?.for_review.find((p) => p.path === path);
  const drafted = pieces.data?.drafted.find((p) => p.path === path) ?? pieces.data?.approved.find((p) => p.path === path);
  const [note, setNote] = useDraft(draftKey(id, 'bell', 'piece', path));
  const act = useAction();
  const decide = (d: 'approve' | 'decline') =>
    void act.run(() => api.reviewPiece(id, path, d, note.trim()).then(() => done({ word: d === 'approve' ? 'APPROVED' : 'DECLINED', yes: d === 'approve', note: note.trim() })));
  const read = (
    <a className={css.link} href={linkTo({ tab: 'records', path: `doc/${path}` })} onClick={() => setOverlay(null)}>
      Read it in Records ›
    </a>
  );
  if (review || failed)
    return (
      <div className={css.panel}>
        {failed && (
          <>
            <p className={css.note}>The reader tried 3 times and made no draft. The last time, it said: <em>{failed.failed_reason}</em></p>
            <p className={css.note}>There may be an unfinished draft on Substack. Delete it if you find one.</p>
          </>
        )}
        {review?.last && (
          <p className={css.note}>
            Last time you {review.last.state === 'declined' ? 'declined it' : 'approved it'}: {review.last.note}
          </p>
        )}
        {read}
        <input id={`piece-note-${path}`} className={css.input} value={note} onChange={(e) => setNote(e.target.value)} placeholder={`Your note to ${name} (needed)`} aria-label={`Your note to ${name}`} />
        <div className={css.row}>
          <button type="button" className={css.primary} disabled={!note.trim() || act.busy} onClick={() => decide('approve')}>
            {failed ? 'Approve again' : 'Approve'}
          </button>
          <button type="button" className={css.quiet} disabled={!note.trim() || act.busy} onClick={() => decide('decline')}>
            Decline
          </button>
        </div>
        {act.said && <p className={css.said}>{act.said.text}</p>}
      </div>
    );
  if (drafted)
    return (
      <div className={css.panel}>
        {drafted.draft_url ? (
          <>
            <p className={css.note}>A Substack draft is ready. Read it there and press Publish when it looks right; it is never published without you.</p>
            <a className={css.link} href={drafted.draft_url} target="_blank" rel="noreferrer">
              Open the draft on Substack ›
            </a>
          </>
        ) : (
          <p className={css.note}>Approved. The reader makes a Substack draft of it next.</p>
        )}
        {read}
      </div>
    );
  return pieces.isPending ? <p className={css.note}>Opening the piece…</p> : null;
}
