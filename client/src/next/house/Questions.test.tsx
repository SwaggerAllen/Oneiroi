import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { AnswerQuestion, AskQuestion, Lineage, NoteTask, QuestionsBeside } from './Questions';
import { lineageLines, mayAsk, preferredAnswerer, questionLine, questionsFor, stepStatus, stepWords } from './queueText';

afterEach(cleanup);

const names = { 'resident:lily': 'Lily', 'witness:andrew': 'Andrew' };
const members = [
  { assignee: 'resident:lily', name: 'Lily', kind: 'resident' },
  { assignee: 'witness:andrew', name: 'Andrew', kind: 'witness' },
];

describe('a question beside its step (sunna#157)', () => {
  const step = { act_id: '23.7', type: 'implement', asks: null, layer: 6, assignee: 'claude-code:lily', status: 'active' };
  const q = (act_id: string, status: string, note: string | null = null) => ({ act_id, type: 'question', asks: '23.7', assignee: 'witness:andrew', decision: 'Keep the name?', status, note, layer: 6 });

  it('lists the questions beside a step, each with its answer or open', () => {
    const layers = [[step, q('23.12', 'pending'), q('23.13', 'done', 'Yes; no documents change.')]];
    const qs = questionsFor(layers, '23.7');
    expect(qs.map((x) => x.act_id)).toEqual(['23.12', '23.13']);
    render(<QuestionsBeside questions={qs} names={names} />);
    expect(screen.getByText('23.12 to Andrew: Keep the name? — open, with Andrew')).toBeTruthy();
    expect(screen.getByText('23.13 to Andrew: Keep the name? — answered: Yes; no documents change.')).toBeTruthy();
  });

  it('is asked by the step holder (her Claude Code counting as hers), the owner or a witness, in the open layer only', () => {
    const task = { status: 'open', owner: 'resident:scarlett', open_layer: 6 };
    expect(mayAsk(step, task, 'resident:lily')).toBe(true);
    expect(mayAsk(step, task, 'witness:andrew')).toBe(true);
    expect(mayAsk(step, task, 'resident:scarlett')).toBe(true);
    expect(mayAsk(step, task, 'resident:other')).toBe(false);
    expect(mayAsk({ ...step, layer: 7 }, task, 'resident:lily')).toBe(false);
    expect(mayAsk({ ...step, type: 'question' }, task, 'witness:andrew')).toBe(false);
  });

  it('asks with an answerer and the decision, and waits for both', () => {
    const onAsk = vi.fn();
    render(<AskQuestion members={members} busy={false} onAsk={onAsk} />);
    const button = screen.getByRole('button', { name: 'Ask' }) as HTMLButtonElement;
    expect(button.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText('Who answers'), { target: { value: 'witness:andrew' } });
    fireEvent.change(screen.getByLabelText('The exact decision needed'), { target: { value: 'Keep the name?' } });
    fireEvent.click(button);
    expect(onAsk).toHaveBeenCalledWith('witness:andrew', 'Keep the name?');
  });

  it('is answered on its page by its answerer, the answer its note, and waits for words', () => {
    const onAnswer = vi.fn();
    const onAnswerChange = vi.fn();
    const props = { answerer: 'Andrew', mine: true, mayTakeOver: true, busy: false, onAnswerChange, onAnswer, onTakeOver: vi.fn() };
    const { rerender } = render(<AnswerQuestion {...props} answer="" />);
    const button = screen.getByRole('button', { name: 'Answer' }) as HTMLButtonElement;
    expect(button.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText('Your answer'), { target: { value: 'Yes' } });
    expect(onAnswerChange).toHaveBeenCalledWith('Yes');
    rerender(<AnswerQuestion {...props} answer="  Yes; no documents change. " />);
    fireEvent.click(screen.getByRole('button', { name: 'Answer' }));
    expect(onAnswer).toHaveBeenCalledWith('Yes; no documents change.');
    expect(screen.queryByRole('button', { name: 'Answer it myself' })).toBeNull();
  });

  it("names its answerer to anyone else, and lets the owner or a witness take it over", () => {
    const onTakeOver = vi.fn();
    const props = { answerer: 'Lily', mine: false, busy: false, answer: '', onAnswerChange: vi.fn(), onAnswer: vi.fn(), onTakeOver };
    const { rerender } = render(<AnswerQuestion {...props} mayTakeOver={false} />);
    expect(screen.getByText('Lily answers it.')).toBeTruthy();
    expect(screen.queryByLabelText('Your answer')).toBeNull();
    expect(screen.queryByRole('button', { name: 'Answer it myself' })).toBeNull();
    rerender(<AnswerQuestion {...props} mayTakeOver />);
    fireEvent.click(screen.getByRole('button', { name: 'Answer it myself' }));
    expect(onTakeOver).toHaveBeenCalled();
  });

  describe('a question goes to a resident first, and to a witness when it is his (sunna#178)', () => {
    const house = [
      { assignee: 'witness:andrew', name: 'Andrew', kind: 'witness' },
      { assignee: 'resident:lily', name: 'Lily', kind: 'resident' },
      { assignee: 'resident:scarlett', name: 'Scarlett', kind: 'resident' },
    ];

    it('lists residents first and preselects the step holder\'s resident, her Claude Code counting as her', () => {
      expect(preferredAnswerer('claude-code:lily', 'resident:scarlett', house)).toBe('resident:lily');
      expect(preferredAnswerer('resident:scarlett', 'resident:lily', house)).toBe('resident:scarlett');
      expect(preferredAnswerer('witness:andrew', 'resident:scarlett', house)).toBe('resident:scarlett');
      expect(preferredAnswerer('witness:andrew', 'witness:andrew', house)).toBe('');
      render(<AskQuestion members={house} preferred={preferredAnswerer('claude-code:lily', 'witness:andrew', house)} busy={false} onAsk={vi.fn()} />);
      const select = screen.getByLabelText('Who answers') as HTMLSelectElement;
      expect(select.value).toBe('resident:lily');
      expect(Array.from(select.options).map((o) => o.textContent)).toEqual(['Choose a member', 'Lily', 'Scarlett', 'Andrew (witness)']);
    });

    it('lets a resident answerer pass it to her witness with a required note, choosing him when there are more', () => {
      const onPass = vi.fn();
      const props = { answerer: 'Lily', mine: true, mayTakeOver: false, busy: false, answer: '', onAnswerChange: vi.fn(), onAnswer: vi.fn(), onTakeOver: vi.fn(), onPass };
      const { rerender } = render(<AnswerQuestion {...props} witnesses={[house[0]]} />);
      const pass = screen.getByRole('button', { name: 'Pass to Andrew' }) as HTMLButtonElement;
      expect(pass.disabled).toBe(true);
      fireEvent.change(screen.getByLabelText('Why it is his decision, and what you recommend'), { target: { value: ' His call; I recommend yes. ' } });
      fireEvent.click(pass);
      expect(onPass).toHaveBeenCalledWith('witness:andrew', 'His call; I recommend yes.');

      const two = [house[0], { assignee: 'witness:beth', name: 'Beth', kind: 'witness' }];
      rerender(<AnswerQuestion {...props} witnesses={two} />);
      fireEvent.change(screen.getByLabelText('Pass to'), { target: { value: 'witness:beth' } });
      fireEvent.change(screen.getByLabelText('Why it is his decision, and what you recommend'), { target: { value: 'Hers.' } });
      fireEvent.click(screen.getByRole('button', { name: 'Pass to Beth' }));
      expect(onPass).toHaveBeenLastCalledWith('witness:beth', 'Hers.');

      // Not hers to pass: no control.
      rerender(<AnswerQuestion {...props} witnesses={[]} />);
      expect(screen.queryByRole('button', { name: /Pass to/ })).toBeNull();
    });

    it('shows the witness her note above his answer box, and says it on the question\'s line', () => {
      const props = { answerer: 'Andrew', mayTakeOver: false, busy: false, answer: '', onAnswerChange: vi.fn(), onAnswer: vi.fn(), onTakeOver: vi.fn() };
      const routed = { by: 'Lily', note: 'His call; I recommend yes.' };
      const { rerender } = render(<AnswerQuestion {...props} mine routed={routed} />);
      expect(screen.getByText('Lily passed it to you: His call; I recommend yes.')).toBeTruthy();
      expect(screen.getByLabelText('Your answer')).toBeTruthy();
      rerender(<AnswerQuestion {...props} mine={false} routed={routed} />);
      expect(screen.getByText('Lily passed it to Andrew: His call; I recommend yes.')).toBeTruthy();
      const q = { act_id: '23.12', assignee: 'witness:andrew', decision: 'Keep the name?', status: 'pending', note: null, routed: { from: 'resident:lily', note: 'His call.' } };
      expect(questionLine(q, names)).toBe('23.12 to Andrew: Keep the name? — passed on by Lily: His call. — open, with Andrew');
    });
  });

  it("says what a question's page and a release's are", () => {
    expect(stepWords({ type: 'question', asks: '23.7', decision: 'Keep the name?', assignee: 'witness:andrew' }, names)).toMatch(/Asked beside 23\.7: Keep the name\? Andrew answers it/);
    expect(stepWords({ type: 'release', awaiting_release: true, assignee: 'witness:andrew' }, names)).toMatch(/never finished by hand/);
    expect(stepWords({ type: 'implement', assignee: 'claude-code:lily' }, names)).toBeNull();
  });
});

describe('a release waits on main (sunna#161)', () => {
  it('says so on its card', () => {
    expect(stepStatus({ view: 'active', reason: null, ready_at: null, updated_at: new Date().toISOString(), line: null, type: 'release', awaiting_release: true })).toMatch(/^waits on the release into main/);
  });
});

describe("a task's lineage and notes (sunna#152, #156, #159)", () => {
  const page = {
    frozen: { act: '23.4', artifact: 'house/h:doc/proposal.md', pin: '730ae31abcdef0123' },
    successors: { act: '23.5', note: 'systems/sunna.md and its reasons', pr: 'github:pr/187' },
    task: { source_task: 22, source_act: '22.7' },
  };

  it('names the frozen pin, the successor documents and where it was found', () => {
    expect(lineageLines(page)).toEqual([
      'Frozen proposal: house/h:doc/proposal.md at 730ae31abcde, approved by 23.4.',
      'Successor documents (23.5, github:pr/187): systems/sunna.md and its reasons.',
      'Found while working on task #22, 22.7.',
    ]);
    render(<Lineage page={page} />);
    expect(screen.getByLabelText('Lineage')).toBeTruthy();
    cleanup();
    render(<Lineage page={{ frozen: null, successors: null, task: {} }} />);
    expect(screen.queryByLabelText('Lineage')).toBeNull();
  });

  it('notes the task with words, never empty', () => {
    const onNote = vi.fn();
    render(<NoteTask busy={false} onNote={onNote} />);
    const button = screen.getByRole('button', { name: 'Add the note' }) as HTMLButtonElement;
    expect(button.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText('A note on the task (it moves nothing)'), { target: { value: 'Migration: drafting.' } });
    fireEvent.click(button);
    expect(onNote).toHaveBeenCalledWith('Migration: drafting.');
  });
});
