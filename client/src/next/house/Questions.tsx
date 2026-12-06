import { useState } from 'react';
import { Select, TextArea } from '../settings/common';
import * as css from '../settings/settings.css';
import { lineageLines, type Names, questionLine } from './queueText';

type Member = { assignee: string; name: string; kind: string };
type Question = { act_id: string; assignee: string; decision?: string | null; status: string; note?: string | null; routed?: { from: string; note: string | null } | null };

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
 * The questions asked beside a step (sunna#157), each to its answerer
 * with its answer once given; the step itself is never blocked by them.
 */
export function QuestionsBeside({ questions, names }: { questions: Question[]; names: Names }) {
  if (questions.length === 0) return null;
  return (
    <div aria-label="Questions beside it">
      <p className={css.subheading}>Questions beside it</p>
      {questions.map((q) => (
        <p key={q.act_id} className={css.meta}>
          {questionLine(q, names)}
        </p>
      ))}
    </div>
  );
}

/**
 * Answer a question (sunna#157) on its own page: its answerer writes the
 * answer, which is the question's finish and its note, naming the
 * maintained documents it changes or that it changes none. Anyone else
 * reads who answers it; the task's owner or a witness may take it to
 * answer themselves, which assigns it to them.
 *
 * A resident answerer may pass it to a witness instead (sunna#178), with
 * a note saying why it is his decision and what she recommends; the
 * witness then sees her note above his answer box. `witnesses` are those
 * she may pass it to: none when it is not hers to pass.
 */
export function AnswerQuestion({
  answerer,
  mine,
  mayTakeOver,
  busy,
  answer,
  onAnswerChange,
  onAnswer,
  onTakeOver,
  witnesses = [],
  onPass,
  routed = null,
}: {
  answerer: string;
  mine: boolean;
  mayTakeOver: boolean;
  busy: boolean;
  answer: string;
  onAnswerChange: (text: string) => void;
  onAnswer: (text: string) => void;
  onTakeOver: () => void;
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
        {mayTakeOver && (
          <div className={css.row}>
            <button type="button" className={css.secondary} disabled={busy} onClick={onTakeOver}>
              Answer it myself
            </button>
          </div>
        )}
      </div>
    );
  return (
    <div className={css.column} aria-label="Answer">
      {passedLine}
      <TextArea label="Your answer" value={answer} onChange={(e) => onAnswerChange(e.target.value)} />
      <p className={css.meta}>The decision, and the maintained documents it changes, or that it changes none. It goes back to the step that asked.</p>
      <div className={css.row}>
        <button type="button" className={css.primary} disabled={busy || !answer.trim()} onClick={() => onAnswer(answer.trim())}>
          Answer
        </button>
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
      <TextArea label="Why it is his decision, and what you recommend" value={note} onChange={(e) => setNote(e.target.value)} />
      <div className={css.row}>
        <button
          type="button"
          className={css.secondary}
          disabled={busy || !note.trim()}
          onClick={() => {
            onPass(chosen.assignee, note.trim());
            setNote('');
          }}
        >
          Pass to {chosen.name}
        </button>
      </div>
    </div>
  );
}

/**
 * Ask a question beside a step (sunna#157): a member to answer it and the
 * exact decision needed. It wakes the answerer and never blocks the step;
 * the answer comes back to its holder and onto its record. A question
 * goes to a resident first (sunna#178), who passes it to a witness when
 * it is his: residents are listed first and `preferred` (the step's
 * holder's resident, else the task's owner if a resident) is chosen at
 * the start; a witness stays choosable.
 */
export function AskQuestion({ members, preferred = '', busy, onAsk }: { members: Member[]; preferred?: string; busy: boolean; onAsk: (answerer: string, decision: string) => void }) {
  const [answerer, setAnswerer] = useState(preferred);
  const [decision, setDecision] = useState('');
  const ordered = [...members.filter((m) => m.kind === 'resident'), ...members.filter((m) => m.kind !== 'resident')];
  return (
    <div className={css.column} aria-label="Ask a question">
      <p className={css.subheading}>Ask a question</p>
      <p className={css.note}>It sits beside this step and never blocks it. Its answerer is woken, and the answer comes back to the step's holder and onto its record. Ask a resident first: she passes it to a witness when the decision is his.</p>
      <Select label="Who answers" value={answerer} onChange={setAnswerer}>
        <option value="">Choose a member</option>
        {ordered.map((m) => (
          <option key={m.assignee} value={m.assignee}>
            {m.name}
            {m.kind === 'witness' ? ' (witness)' : ''}
          </option>
        ))}
      </Select>
      <TextArea label="The exact decision needed" value={decision} onChange={(e) => setDecision(e.target.value)} />
      <div className={css.row}>
        <button
          type="button"
          className={css.secondary}
          disabled={busy || !answerer || !decision.trim()}
          onClick={() => {
            onAsk(answerer, decision.trim());
            setDecision('');
          }}
        >
          Ask
        </button>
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
      <TextArea label="A note on the task (it moves nothing)" value={note} onChange={(e) => setNote(e.target.value)} />
      <div className={css.row}>
        <button
          type="button"
          className={css.secondary}
          disabled={busy || !note.trim()}
          onClick={() => {
            onNote(note.trim());
            setNote('');
          }}
        >
          Add the note
        </button>
      </div>
    </div>
  );
}
