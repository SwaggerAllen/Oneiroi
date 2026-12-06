import { useState } from 'react';
import { Select, TextArea } from '../settings/common';
import * as css from '../settings/settings.css';
import { lineageLines, type Names, questionLine } from './queueText';

type Member = { assignee: string; name: string; kind: string };
type Question = { act_id: string; assignee: string; decision?: string | null; status: string; note?: string | null };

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
}: {
  answerer: string;
  mine: boolean;
  mayTakeOver: boolean;
  busy: boolean;
  answer: string;
  onAnswerChange: (text: string) => void;
  onAnswer: (text: string) => void;
  onTakeOver: () => void;
}) {
  if (!mine)
    return (
      <div className={css.column} aria-label="Answer">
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
      <TextArea label="Your answer" value={answer} onChange={(e) => onAnswerChange(e.target.value)} />
      <p className={css.meta}>The decision, and the maintained documents it changes, or that it changes none. It goes back to the step that asked.</p>
      <div className={css.row}>
        <button type="button" className={css.primary} disabled={busy || !answer.trim()} onClick={() => onAnswer(answer.trim())}>
          Answer
        </button>
      </div>
    </div>
  );
}

/**
 * Ask a question beside a step (sunna#157): a member to answer it and the
 * exact decision needed. It wakes the answerer and never blocks the step;
 * the answer comes back to its holder and onto its record.
 */
export function AskQuestion({ members, busy, onAsk }: { members: Member[]; busy: boolean; onAsk: (answerer: string, decision: string) => void }) {
  const [answerer, setAnswerer] = useState('');
  const [decision, setDecision] = useState('');
  return (
    <div className={css.column} aria-label="Ask a question">
      <p className={css.subheading}>Ask a question</p>
      <p className={css.note}>It sits beside this step and never blocks it. Its answerer is woken, and the answer comes back to the step's holder and onto its record.</p>
      <Select label="Who answers" value={answerer} onChange={setAnswerer}>
        <option value="">Choose a member</option>
        {members.map((m) => (
          <option key={m.assignee} value={m.assignee}>
            {m.name}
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
