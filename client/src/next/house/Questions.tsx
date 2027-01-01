import { QueueCopy } from './SpaceCopy';
import { useState } from 'react';
import type { QueueQuestion } from '../../api/types';
import { Field, Select, TextArea } from '../settings/common';
import * as css from '../settings/settings.css';
import { lineageLines, type Names, questionLine } from './queueText';
import { ConfirmButton } from './actions';

type Member = { assignee: string; name: string; kind: string };

/**
 * A task's lineage (sunna#152, #156): the proposal frozen at its final
 * review's approved pin, the successor documents the decision transfer's
 * finish named with its pull request, and the task and step an adjacent
 * task was found in. Nothing when there is none.
 */
export function Lineage({ page }: { page: Parameters<typeof lineageLines>[0] }) {
  const lines = lineageLines(page);
  if (lines.length === 0) return null;
  return (
    <section className={css.card} aria-label="Lineage">
      {lines.map((l) => (
        <p key={l} className={css.meta}>
          {l}
        </p>
      ))}
    </section>
  );
}

/**
 * The questions attached to a step (sunna#197), each by its citation to
 * its answerer, with where it stands; each opens its own page. The step's
 * work goes on beside them; its close waits for the open ones. Under a
 * removed step, each is kept and marked removed.
 */
export function QuestionsBeside({ questions, names, href, removed = false, title = 'Questions beside it' }: { questions: QueueQuestion[]; names: Names; href: (q: QueueQuestion) => string; removed?: boolean; title?: string }) {
  if (questions.length === 0) return null;
  return (
    <div aria-label={title}>
      <p className={css.subheading}>
        {title}
        {removed ? ' (removed)' : ''}
      </p>
      {questions.map((q) => (
        <p key={q.citation} className={css.meta}>
          <a className={css.linkButton} href={href(q)}>
            {q.citation}
          </a>
          {questionLine(q, names).slice(q.citation.length)}<QueueCopy kind="question" target={q.citation} />
          {removed ? ' · removed' : ''}
        </p>
      ))}
    </div>
  );
}

/**
 * Answer a question (sunna#197, `queue_answer`) on its own page: its
 * answerer alone writes the answer, naming the maintained documents it
 * changes or that it changes none. Anyone else reads who answers it.
 *
 * A resident answerer may pass it to a witness instead (sunna#178), with
 * a note saying why it is his decision and what she recommends; the
 * witness then sees her note above his answer box. `witnesses` are those
 * she may pass it to: none when it is not hers to pass.
 */
export function AnswerQuestion({
  answerer,
  mine,
  busy,
  answer,
  onAnswerChange,
  onAnswer,
  witnesses = [],
  onPass,
  routed = null,
}: {
  answerer: string;
  mine: boolean;
  busy: boolean;
  answer: string;
  onAnswerChange: (text: string) => void;
  onAnswer: (text: string) => void;
  witnesses?: Member[];
  onPass?: (witness: string, note: string) => void;
  routed?: { by: string; note: string | null } | null;
}) {
  const passedLine = routed && <p className={css.note}>{`${routed.by} passed it to ${mine ? 'you' : answerer}: ${routed.note ?? ''}`}</p>;
  if (!mine)
    return (
      <div className={css.column} aria-label="Answer">
        {passedLine}
        <p className={css.note}>{answerer} answers it.</p>
      </div>
    );
  return (
    <div className={css.column} aria-label="Answer">
      {passedLine}
      <TextArea cite label="Your answer" value={answer} onChange={(e) => onAnswerChange(e.target.value)} />
      <p className={css.meta}>The decision, and the maintained documents it changes, or that it changes none. It goes onto the asking step's record, and the step may close on it.</p>
      <div className={css.row}>
        <ConfirmButton label="Answer" missing={answer.trim() ? null : 'answer'} saving={busy} onPress={() => onAnswer(answer.trim())} />
      </div>
      {onPass && witnesses.length > 0 && <PassQuestion witnesses={witnesses} busy={busy} onPass={onPass} />}
    </div>
  );
}

/**
 * Pass a question to a witness (sunna#178): when the decision is his, not
 * hers, with a required note saying why and what she recommends. With
 * more than one witness she chooses which.
 */
function PassQuestion({ witnesses, busy, onPass }: { witnesses: Member[]; busy: boolean; onPass: (witness: string, note: string) => void }) {
  const [to, setTo] = useState(witnesses[0].assignee);
  const [note, setNote] = useState('');
  const chosen = witnesses.find((w) => w.assignee === to) ?? witnesses[0];
  return (
    <div className={css.column} aria-label="Pass it to a witness">
      <p className={css.meta}>If the decision is your witness's, not yours, pass it to him: he answers it then, and the step that asked goes on.</p>
      {witnesses.length > 1 && (
        <Select label="Pass to" value={chosen.assignee} onChange={setTo}>
          {witnesses.map((w) => (
            <option key={w.assignee} value={w.assignee}>
              {w.name}
            </option>
          ))}
        </Select>
      )}
      <TextArea cite label="Why it is his decision, and what you recommend" value={note} onChange={(e) => setNote(e.target.value)} />
      <div className={css.row}>
        <ConfirmButton
          primary={false}
          label={`Pass to ${chosen.name}`}
          missing={note.trim() ? null : 'note'}
          saving={busy}
          onPress={() => {
            onPass(chosen.assignee, note.trim());
            setNote('');
          }}
        />
      </div>
    </div>
  );
}

/** What the ask form sends (sunna#197): `asks` and `supersedes` are the caller's. */
export type Asked = { answerer: string; decision: string; lean: string; subject?: string; discussion?: string };

/**
 * Ask a question beside a step (sunna#197): a member to answer it, the
 * exact decision needed and the asker's lean, required: what the decision
 * will be if nobody answers. A subject (a document's citation) and a
 * discussion (a thread's) are optional. It wakes the answerer; the step's
 * work goes on, on the lean, and its close waits for the answer.
 *
 * A question goes to a resident first (sunna#178), who passes it to a
 * witness when it is his: residents are listed first and `preferred` (the
 * step's holder's resident, else the task's owner if a resident) is chosen
 * at the start; a witness stays choosable. Superseding opens it filled in
 * from the question it replaces (`initial`).
 */
export function AskQuestion({
  members,
  preferred = '',
  initial,
  superseding,
  busy,
  onAsk,
  onCancel,
}: {
  members: Member[];
  preferred?: string;
  initial?: Partial<Asked>;
  superseding?: string;
  busy: boolean;
  onAsk: (asked: Asked) => void;
  onCancel?: () => void;
}) {
  const [answerer, setAnswerer] = useState(initial?.answerer ?? preferred);
  const [decision, setDecision] = useState(initial?.decision ?? '');
  const [lean, setLean] = useState(initial?.lean ?? '');
  const [subject, setSubject] = useState(initial?.subject ?? '');
  const [discussion, setDiscussion] = useState(initial?.discussion ?? '');
  const ordered = [...members.filter((m) => m.kind === 'resident'), ...members.filter((m) => m.kind !== 'resident')];
  const title = superseding ? `Supersede ${superseding}` : 'Ask a question';
  return (
    <div className={css.column} aria-label={title}>
      <p className={css.subheading}>{title}</p>
      <p className={css.note}>
        {superseding
          ? `A new question beside the same step, replacing ${superseding}: each links to the other, and ${superseding} closes as superseded.`
          : "It sits beside this step. Its answerer is woken; the step's work goes on, on your lean, and its close waits for the answer. Ask a resident first: she passes it to a witness when the decision is his."}
      </p>
      <Select label="Who answers" value={answerer} onChange={setAnswerer}>
        <option value="">Choose a member</option>
        {ordered.map((m) => (
          <option key={m.assignee} value={m.assignee}>
            {m.name}
            {m.kind === 'witness' ? ' (witness)' : ''}
          </option>
        ))}
      </Select>
      <TextArea cite label="The exact decision needed" value={decision} onChange={(e) => setDecision(e.target.value)} />
      <TextArea cite label="Your lean" value={lean} onChange={(e) => setLean(e.target.value)} />
      <p className={css.meta}>What the decision will be if nobody answers. Required.</p>
      <Field label="Subject (a document's citation, optional)" value={subject} onChange={(e) => setSubject(e.target.value)} />
      <Field label="Discussion (a thread's citation, optional)" value={discussion} onChange={(e) => setDiscussion(e.target.value)} />
      <div className={css.row}>
        <ConfirmButton
          primary={false}
          label={superseding ? 'Ask instead' : 'Ask'}
          missing={!answerer ? 'answerer' : !decision.trim() ? 'decision' : !lean.trim() ? 'lean' : null}
          saving={busy}
          onPress={() => {
            onAsk({ answerer, decision: decision.trim(), lean: lean.trim(), ...(subject.trim() ? { subject: subject.trim() } : {}), ...(discussion.trim() ? { discussion: discussion.trim() } : {}) });
            setDecision('');
            setLean('');
            setSubject('');
            setDiscussion('');
          }}
        />
        {onCancel && (
          <button type="button" className={css.quiet} onClick={onCancel}>
            Cancel
          </button>
        )}
      </div>
    </div>
  );
}

/** Withdraw a question (sunna#197): its asker, the task's owner or a witness, with a required note; the lean stands as the decision on the record. */
export function WithdrawQuestion({ busy, onWithdraw }: { busy: boolean; onWithdraw: (note: string) => void }) {
  const [note, setNote] = useState('');
  return (
    <div className={css.column} aria-label="Withdraw it">
      <TextArea cite label="Why it is withdrawn" value={note} onChange={(e) => setNote(e.target.value)} />
      <p className={css.meta}>The lean stands as the decision on the record, the note saying so.</p>
      <div className={css.row}>
        <ConfirmButton primary={false} label="Withdraw" missing={note.trim() ? null : 'note'} saving={busy} onPress={() => onWithdraw(note.trim())} />
      </div>
    </div>
  );
}

/**
 * A note on the task (sunna#159), its owner's or a witness's: in its
 * history, on its page and its index document; it moves nothing and does
 * not fork the task.
 */
export function NoteTask({ busy, onNote }: { busy: boolean; onNote: (note: string) => void }) {
  const [note, setNote] = useState('');
  return (
    <div className={css.column} aria-label="Note on the task">
      <TextArea cite label="A note on the task (it moves nothing)" value={note} onChange={(e) => setNote(e.target.value)} />
      <div className={css.row}>
        <ConfirmButton
          primary={false}
          label="Add the note"
          missing={note.trim() ? null : 'note'}
          saving={busy}
          onPress={() => {
            onNote(note.trim());
            setNote('');
          }}
        />
      </div>
    </div>
  );
}
