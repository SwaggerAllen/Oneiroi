import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { QueueTaskPage } from '../../api/types';
import { installApi, type ApiMocks } from '../../stories/mockApi';
import { WorkHome } from '../App';
import { useNavMemory } from '../state/nav';
import { SubjectContext, type Subject } from '../state/resident';
import { useShell } from '../state/store';
import { startAt } from '../state/testing';
import { AnswerQuestion, AskQuestion, Lineage, NoteTask, QuestionsBeside } from './Questions';
import { askerWords, decisionWords, heldByQuestions, historyOfQuestion, lineageLines, leanWords, mayAsk, mayCloseQuestion, openQuestionsOn, preferredAnswerer, questionBy, questionLine, questionsBeside, questionsByStep, stepStatus, stepWords, workLayers } from './queueText';
import { activity, overview, question, questionRead, questions, queueApi, taskPageQuestions } from './storyData';

window.matchMedia ??= (query: string) =>
  ({ matches: false, media: query, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList;
Element.prototype.animate ??= () => ({ finished: Promise.resolve(), cancel: () => undefined, onfinish: null }) as unknown as Animation;

beforeEach(() => {
  useShell.setState(useShell.getInitialState(), true);
  useNavMemory.setState(useNavMemory.getInitialState(), true);
});
afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

const names = { 'resident:lily': 'Lily', 'witness:andrew': 'Andrew' };
const members = [
  { assignee: 'resident:lily', name: 'Lily', kind: 'resident' },
  { assignee: 'witness:andrew', name: 'Andrew', kind: 'witness' },
];

const WORK: Subject = { id: 'work', slug: 'work', name: 'Work', kind: 'work' };

/** Work at a path, the house's queue mocked; Andrew (witness:a1) views unless `me` says otherwise. */
function mount(at: string, mocks: ApiMocks = {}) {
  installApi({ ...queueApi, residents: [] as never, ...mocks });
  startAt(at);
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  render(
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={WORK}>
        <WorkHome />
      </SubjectContext.Provider>
    </QueryClientProvider>,
  );
}

// Task #1 with an implement of Andrew's, active, at 1.2: its own questions decide what it may close on.
const building = (qs = [question()]): QueueTaskPage => ({
  ...taskPageQuestions,
  layers: [[activity(0)], [activity(1, { type: 'implement', name: 'Build', slot: null, assignee: 'witness:a1', status: 'active', view: 'active', gated: false })]],
  questions: qs,
});

describe('a question is its own object, beside one step (sunna#197)', () => {
  const lq = (extra: Parameters<typeof question>[0] = {}) => question({ asks: '23.7', citation: '23.7/q1', answerer: 'witness:andrew', asker: 'coder:lily', owner: 'resident:lily', decision: 'Keep the name?', ...extra });

  it('lists the questions beside a step by citation, each with its answer or open, each opening its page', () => {
    const qs = [lq(), lq({ citation: '23.7/q2', n: 2, status: 'answered', answer: 'Yes; no documents change.' }), lq({ citation: '23.8/q1', asks: '23.8' })];
    const beside = questionsBeside(qs, '23.7');
    expect(beside.map((x) => x.citation)).toEqual(['23.7/q1', '23.7/q2']);
    render(<QuestionsBeside questions={beside} names={names} href={(x) => `#/q/${x.citation}`} />);
    expect(screen.getByText((_, el) => el?.tagName === 'P' && el.textContent === '23.7/q1 to Andrew: Keep the name? — open, with Andrew')).toBeTruthy();
    expect(screen.getByText((_, el) => el?.tagName === 'P' && el.textContent === '23.7/q2 to Andrew: Keep the name? — answered: Yes; no documents change.')).toBeTruthy();
    expect(screen.getByRole('link', { name: '23.7/q1' }).getAttribute('href')).toBe('#/q/23.7/q1');
  });

  it('says each status in words: withdrawn with its note, superseded by its successor', () => {
    expect(questionLine(lq({ status: 'withdrawn', note: 'Not needed.' }), names)).toBe('23.7/q1 to Andrew: Keep the name? — withdrawn: Not needed.');
    expect(questionLine(lq({ status: 'superseded', superseded_by: '23.7/q2' }), names)).toBe('23.7/q1 to Andrew: Keep the name? — superseded by 23.7/q2');
  });

  it('finds a question by its citation or its old alias', () => {
    expect(questionBy(questions, '1.2/q1')?.citation).toBe('1.2/q1');
    expect(questionBy(questions, '1.5')?.citation).toBe('1.1/q2');
    expect(questionBy(questions, '1.6')).toBeUndefined();
  });

  it('shows a lean as written, and a migrated one that never had one as not recorded, never written in', () => {
    expect(leanWords(lq())).toBe('One piece, in two parts.');
    expect(leanWords(lq({ lean: null, lean_recorded: false }))).toBe('not recorded');
  });

  it('says a migrated question with no decision or asker recorded as not recorded, never written in', () => {
    const bare = lq({ decision: null, asker: null, asked_at: null });
    expect(decisionWords(bare)).toBe('decision not recorded');
    expect(askerWords(bare, names)).toBe('not recorded');
    expect(askerWords(lq(), names)).toBe("Lily's coder");
    expect(questionLine(bare, names)).toBe('23.7/q1 to Andrew: decision not recorded — open, with Andrew');
    // Nobody recorded as its asker: only the owner or a witness may close it.
    expect(mayCloseQuestion(bare, 'resident:scarlett', 'resident:lily')).toBe(false);
    expect(mayCloseQuestion(bare, 'resident:scarlett', 'witness:andrew')).toBe(true);
  });

  it("reads its history from its asking step's lines that name it by citation, never a longer one's", () => {
    const row = (act_id: string, what: string) => ({ act_id, what, note: null });
    const rows = [row('23.7', '23.7/q1 asked'), row('23.7', '23.7/q1 routed to witness:andrew'), row('23.7', '23.7/q10 asked'), row('23.7', 'done'), row('23.8', '23.8/q1 asked')];
    expect(historyOfQuestion(rows, lq()).map((h) => h.what)).toEqual(['23.7/q1 asked', '23.7/q1 routed to witness:andrew']);
  });

  it('is asked by the step holder (her coder counting as hers), the owner or a witness, in the open layer only', () => {
    const step = { act_id: '23.7', type: 'implement', layer: 6, assignee: 'coder:lily' };
    const task = { status: 'open', owner: 'resident:scarlett', open_layer: 6 };
    expect(mayAsk(step, task, 'resident:lily')).toBe(true);
    expect(mayAsk(step, task, 'witness:andrew')).toBe(true);
    expect(mayAsk(step, task, 'resident:scarlett')).toBe(true);
    expect(mayAsk(step, task, 'resident:other')).toBe(false);
    expect(mayAsk({ ...step, layer: 7 }, task, 'resident:lily')).toBe(false);
  });

  it('is withdrawn or superseded by its asker (her coder counting as hers), the owner or a witness', () => {
    const q = lq();
    expect(mayCloseQuestion(q, 'resident:scarlett', 'resident:lily')).toBe(true);
    expect(mayCloseQuestion(q, 'resident:scarlett', 'resident:scarlett')).toBe(true);
    expect(mayCloseQuestion(q, 'resident:scarlett', 'witness:andrew')).toBe(true);
    expect(mayCloseQuestion(q, 'resident:scarlett', 'resident:other')).toBe(false);
  });

  it('asks with an answerer, the decision and a required lean, a subject and discussion optional', () => {
    const onAsk = vi.fn();
    render(<AskQuestion members={members} busy={false} onAsk={onAsk} />);
    const button = screen.getByRole('button', { name: 'Ask' }) as HTMLButtonElement;
    expect(screen.getByText('What the decision will be if nobody answers. Required.')).toBeTruthy();
    fireEvent.change(screen.getByLabelText('Who answers'), { target: { value: 'witness:andrew' } });
    fireEvent.change(screen.getByLabelText('The exact decision needed'), { target: { value: 'Keep the name?' } });
    // No lean, no question: "no lean" is not a value.
    expect(button.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText('Your lean'), { target: { value: '   ' } });
    expect(button.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText('Your lean'), { target: { value: ' Keep it. ' } });
    expect(button.disabled).toBe(false);
    fireEvent.click(button);
    expect(onAsk).toHaveBeenLastCalledWith({ answerer: 'witness:andrew', decision: 'Keep the name?', lean: 'Keep it.' });
    fireEvent.change(screen.getByLabelText('The exact decision needed'), { target: { value: 'Rename it?' } });
    fireEvent.change(screen.getByLabelText('Your lean'), { target: { value: 'No.' } });
    fireEvent.change(screen.getByLabelText("Subject (a document's citation, optional)"), { target: { value: 'lily:doc/x.md@abc' } });
    fireEvent.change(screen.getByLabelText("Discussion (a thread's citation, optional)"), { target: { value: 'threads/work-task-23' } });
    fireEvent.click(button);
    expect(onAsk).toHaveBeenLastCalledWith({ answerer: 'witness:andrew', decision: 'Rename it?', lean: 'No.', subject: 'lily:doc/x.md@abc', discussion: 'threads/work-task-23' });
  });

  it('is answered on its page by its answerer alone, and waits for words; anyone else reads who answers it', () => {
    const onAnswer = vi.fn();
    const onAnswerChange = vi.fn();
    const props = { answerer: 'Andrew', mine: true, busy: false, onAnswerChange, onAnswer };
    const { rerender } = render(<AnswerQuestion {...props} answer="" />);
    const button = screen.getByRole('button', { name: 'Answer' }) as HTMLButtonElement;
    expect(button.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText('Your answer'), { target: { value: 'Yes' } });
    expect(onAnswerChange).toHaveBeenCalledWith('Yes');
    rerender(<AnswerQuestion {...props} answer="  Yes; no documents change. " />);
    fireEvent.click(screen.getByRole('button', { name: 'Answer' }));
    expect(onAnswer).toHaveBeenCalledWith('Yes; no documents change.');
    rerender(<AnswerQuestion {...props} answerer="Lily" mine={false} answer="" />);
    expect(screen.getByText('Lily answers it.')).toBeTruthy();
    expect(screen.queryByLabelText('Your answer')).toBeNull();
    // Nobody takes it over: answering is the answerer's move alone.
    expect(screen.queryByRole('button', { name: 'Answer it myself' })).toBeNull();
  });

  describe('a question goes to a resident first, and to a witness when it is his (sunna#178)', () => {
    const house = [
      { assignee: 'witness:andrew', name: 'Andrew', kind: 'witness' },
      { assignee: 'resident:lily', name: 'Lily', kind: 'resident' },
      { assignee: 'resident:scarlett', name: 'Scarlett', kind: 'resident' },
    ];

    it("lists residents first and preselects the step holder's resident, her coder counting as her", () => {
      expect(preferredAnswerer('coder:lily', 'resident:scarlett', house)).toBe('resident:lily');
      expect(preferredAnswerer('resident:scarlett', 'resident:lily', house)).toBe('resident:scarlett');
      expect(preferredAnswerer('witness:andrew', 'resident:scarlett', house)).toBe('resident:scarlett');
      expect(preferredAnswerer('witness:andrew', 'witness:andrew', house)).toBe('');
      render(<AskQuestion members={house} preferred={preferredAnswerer('coder:lily', 'witness:andrew', house)} busy={false} onAsk={vi.fn()} />);
      const select = screen.getByLabelText('Who answers') as HTMLSelectElement;
      expect(select.value).toBe('resident:lily');
      expect(Array.from(select.options).map((o) => o.textContent)).toEqual(['Choose a member', 'Lily', 'Scarlett', 'Andrew (witness)']);
    });

    it('lets a resident answerer pass it to her witness with a required note, choosing him when there are more', () => {
      const onPass = vi.fn();
      const props = { answerer: 'Lily', mine: true, busy: false, answer: '', onAnswerChange: vi.fn(), onAnswer: vi.fn(), onPass };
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

    it("shows the witness her note above his answer box, and says it on the question's line", () => {
      const props = { answerer: 'Andrew', busy: false, answer: '', onAnswerChange: vi.fn(), onAnswer: vi.fn() };
      const routed = { by: 'Lily', note: 'His call; I recommend yes.' };
      const { rerender } = render(<AnswerQuestion {...props} mine routed={routed} />);
      expect(screen.getByText('Lily passed it to you: His call; I recommend yes.')).toBeTruthy();
      expect(screen.getByLabelText('Your answer')).toBeTruthy();
      rerender(<AnswerQuestion {...props} mine={false} routed={routed} />);
      expect(screen.getByText('Lily passed it to Andrew: His call; I recommend yes.')).toBeTruthy();
      expect(questionLine(lq({ routed: { from: 'resident:lily', note: 'His call.' } }), names)).toBe('23.7/q1 to Andrew: Keep the name? — passed on by Lily: His call. — open, with Andrew');
    });
  });

  it("says what a release's page says, and nothing for other steps", () => {
    expect(stepWords({ type: 'release', awaiting_release: true })).toMatch(/never finished by hand/);
    expect(stepWords({ type: 'implement' })).toBeNull();
  });
});

describe("a step's close waits for its own open questions (sunna#197)", () => {
  it('names each open question of its own and the three ways it ends', () => {
    const open = openQuestionsOn([question(), question({ citation: '1.2/q2', n: 2, status: 'answered' }), question({ citation: '1.1/q1', asks: '1.1' })], '1.2');
    expect(open.map((x) => x.citation)).toEqual(['1.2/q1']);
    expect(heldByQuestions(open, { 'witness:a1': 'Andrew' })).toBe(
      "Its close waits on 1.2/q1 (Andrew answers it): Finish, Skip, Promote and its decisions wait until it is answered, or withdrawn or superseded by its asker, the task's owner or a witness.",
    );
    expect(heldByQuestions([], {})).toBeNull();
  });

  it('shows Finish and Skip disabled on a step with an open question, naming it', async () => {
    mount('#/work/task/1/act/1.2', { queueTask: building() });
    expect(await screen.findByText(/^Its close waits on 1\.2\/q1 \(you answer/)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'More moves' }));
    fireEvent.change(screen.getByLabelText('Note, or the reason'), { target: { value: 'Done.' } });
    expect((screen.getByRole('button', { name: 'Finish' }) as HTMLButtonElement).disabled).toBe(true);
    expect((screen.getByRole('button', { name: 'Skip' }) as HTMLButtonElement).disabled).toBe(true);
    // A block stays allowed: it does not close the step.
    expect((screen.getByRole('button', { name: 'Block' }) as HTMLButtonElement).disabled).toBe(false);
  });

  it('frees them once its questions are closed', async () => {
    mount('#/work/task/1/act/1.2', { queueTask: building([question({ status: 'answered', answer: 'One.' })]) });
    fireEvent.click(await screen.findByRole('button', { name: 'More moves' }));
    fireEvent.change(screen.getByLabelText('Note, or the reason'), { target: { value: 'Done.' } });
    expect((screen.getByRole('button', { name: 'Finish' }) as HTMLButtonElement).disabled).toBe(false);
    expect((screen.getByRole('button', { name: 'Skip' }) as HTMLButtonElement).disabled).toBe(false);
    expect(screen.queryByText(/^Its close waits on/)).toBeNull();
  });

  it("holds a review's waiver too, a decision on it", async () => {
    const page = { ...taskPageQuestions, questions: [question()] };
    mount('#/work/task/1/act/1.2', { queueTask: page });
    expect(await screen.findByText(/^Its close waits on 1\.2\/q1/)).toBeTruthy();
    expect((screen.getByRole('button', { name: 'Waive' }) as HTMLButtonElement).disabled).toBe(true);
  });

  it('asks beside the step with its lean, answering the citation', async () => {
    const askQuestion = vi.fn(async () => ({ citation: '1.2/q2' }));
    mount('#/work/task/1/act/1.2', { queueTask: building([]), askQuestion });
    fireEvent.change(await screen.findByLabelText('Who answers'), { target: { value: 'resident:r1' } });
    fireEvent.change(screen.getByLabelText('The exact decision needed'), { target: { value: 'One piece?' } });
    fireEvent.change(screen.getByLabelText('Your lean'), { target: { value: 'One.' } });
    fireEvent.click(screen.getByRole('button', { name: 'Ask' }));
    await waitFor(() => expect(askQuestion).toHaveBeenCalledWith(1, { asks: '1.2', answerer: 'resident:r1', decision: 'One piece?', lean: 'One.' }));
    expect(await screen.findByText('Asked as 1.2/q2, beside 1.2.')).toBeTruthy();
  });
});

describe('the task page shows questions beside their steps, never in the layers (sunna#197)', () => {
  it('groups them by asking step, a removed step keeping its own under its id, marked removed', async () => {
    mount('#/work/task/1', { queueTask: taskPageQuestions });
    const removed = await screen.findByLabelText('Questions beside 1.9');
    expect(within(removed).getByText('Questions beside 1.9 (removed)')).toBeTruthy();
    expect(within(removed).getByRole('link', { name: '1.9/q1' }).getAttribute('href')).toBe('#/work/task/1/act/1.9/q1');
    expect(within(removed).getByText(/answered: No map\. · removed$/)).toBeTruthy();
    expect(within(screen.getByLabelText('Questions beside 1.1 · Draft')).getAllByRole('link').map((a) => a.textContent)).toEqual(['1.1/q1', '1.1/q2', '1.1/q3', '1.1/q4']);
    expect(questionsByStep(taskPageQuestions.layers, taskPageQuestions.questions).map((g) => [g.step, g.removed])).toEqual([
      ['1.1', false],
      ['1.2', false],
      ['1.9', true],
    ]);
  });

  it("keeps an older server's question row out of the layers", async () => {
    const row = activity(1, { act_id: '1.3', type: 'question', name: 'Question', asks: '1.2', assignee: 'witness:a1' });
    expect(workLayers([[activity(0)], [activity(1), row]]).map((l) => l.map((a) => a.act_id))).toEqual([['1.1'], ['1.2']]);
    mount('#/work/task/1', { queueTask: { ...taskPageQuestions, layers: [[activity(0)], [activity(1), row]] } });
    const layers = await screen.findByRole('list', { name: 'Layers' });
    expect(within(layers).getAllByRole('button', { name: /^(?!Copy citation)/ }).map((b) => b.getAttribute('aria-label'))).toEqual(['Draft, draft, done', 'Review, review, ready']);
  });
});

describe("a question's own page (sunna#197)", () => {
  const asResident = { ...overview, me: 'resident:r1' };

  it('carries its asker, answerer and owner, decision, lean, subject and discussion, and the pass above the answer box', async () => {
    const answerQuestion = vi.fn(async () => undefined);
    mount('#/work/task/1/act/1.2/q1', { queueTask: taskPageQuestions, answerQuestion });
    expect(await screen.findByRole('heading', { name: 'Is the river essay one piece or two?' })).toBeTruthy();
    const facts = screen.getByLabelText('The question');
    expect(within(facts).getByText("Asked by Lily's coder")).toBeTruthy();
    expect(within(facts).getByText("Answered by you · the task's owner Lily")).toBeTruthy();
    expect(within(facts).getByText('Lean: One piece, in two parts.')).toBeTruthy();
    expect(within(facts).getByRole('link', { name: 'lily:doc/essays/rivers.md@abc1234' })).toBeTruthy();
    expect(within(facts).getByRole('link', { name: 'threads/work-task-1' })).toBeTruthy();
    expect(screen.getByText('Lily passed it to you: His call; I lean one piece.')).toBeTruthy();
    fireEvent.change(screen.getByLabelText('Your answer'), { target: { value: 'One piece.' } });
    fireEvent.click(screen.getByRole('button', { name: 'Answer' }));
    await waitFor(() => expect(answerQuestion).toHaveBeenCalledWith(1, '1.2/q1', 'One piece.'));
  });

  it('offers no Finish, Skip, Reopen or Own layer in More moves: only Withdraw and Supersede', async () => {
    mount('#/work/task/1/act/1.2/q1', { queueTask: taskPageQuestions });
    fireEvent.click(await screen.findByRole('button', { name: 'More moves' }));
    const more = screen.getByLabelText('More moves');
    for (const name of ['Finish', 'Skip', 'Reopen', 'Reopen…', 'Take', 'Block', 'Failed', 'Assign']) expect(screen.queryByRole('button', { name })).toBeNull();
    expect(screen.queryByRole('button', { name: /own layer/i })).toBeNull();
    // The withdraw note's citation "+" (client#47) is no move.
    expect(within(more).getAllByRole('button').filter((b) => b.getAttribute('aria-label') !== 'Add a citation').map((b) => b.textContent)).toEqual(['Withdraw', 'Supersede…']);
  });

  it('is withdrawn with a required note', async () => {
    const withdrawQuestion = vi.fn(async () => undefined);
    mount('#/work/task/1/act/1.2/q1', { queueTask: taskPageQuestions, queue: asResident, withdrawQuestion });
    fireEvent.click(await screen.findByRole('button', { name: 'More moves' }));
    const withdraw = screen.getByRole('button', { name: 'Withdraw' }) as HTMLButtonElement;
    expect(withdraw.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText('Why it is withdrawn'), { target: { value: ' Decided in the thread. ' } });
    fireEvent.click(withdraw);
    await waitFor(() => expect(withdrawQuestion).toHaveBeenCalledWith(1, '1.2/q1', 'Decided in the thread.'));
    expect(await screen.findByText('1.2/q1 is withdrawn.')).toBeTruthy();
  });

  it('is superseded by a new question beside the same step, the form filled from it', async () => {
    const askQuestion = vi.fn(async () => ({ citation: '1.2/q2' }));
    mount('#/work/task/1/act/1.2/q1', { queueTask: taskPageQuestions, queue: asResident, askQuestion });
    fireEvent.click(await screen.findByRole('button', { name: 'More moves' }));
    fireEvent.click(screen.getByRole('button', { name: 'Supersede…' }));
    const form = screen.getByLabelText('Supersede 1.2/q1');
    expect((within(form).getByLabelText('Who answers') as HTMLSelectElement).value).toBe('witness:a1');
    expect((within(form).getByLabelText('Your lean') as HTMLTextAreaElement).value).toBe('One piece, in two parts.');
    fireEvent.change(within(form).getByLabelText('The exact decision needed'), { target: { value: 'One piece, or a series?' } });
    fireEvent.click(within(form).getByRole('button', { name: 'Ask instead' }));
    await waitFor(() =>
      expect(askQuestion).toHaveBeenCalledWith(1, {
        asks: '1.2',
        answerer: 'witness:a1',
        decision: 'One piece, or a series?',
        lean: 'One piece, in two parts.',
        subject: 'lily:doc/essays/rivers.md@abc1234',
        discussion: 'threads/work-task-1',
        supersedes: '1.2/q1',
      }),
    );
  });

  it('offers no withdraw or supersede to anyone else', async () => {
    mount('#/work/task/1/act/1.2/q1', { queueTask: taskPageQuestions, queue: { ...overview, me: 'resident:r2' } });
    expect(await screen.findByText('Andrew answers it.')).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'More moves' })).toBeNull();
  });

  it('opens by its old id, its lean "not recorded", its withdrawal and who closed it', async () => {
    mount('#/work/task/1/act/1.5', { queueTask: taskPageQuestions });
    expect(await screen.findByRole('heading', { name: 'Move the essay to the house?' })).toBeTruthy();
    expect(screen.getByText('Lean: not recorded')).toBeTruthy();
    expect(screen.getByText('Withdrawn: Not needed after all.')).toBeTruthy();
    expect(screen.getByText(/^By you, /)).toBeTruthy();
    expect(screen.getByText(/1\.1\/q2 · beside/)).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'More moves' })).toBeNull();
  });

  it('links a superseded question and its successor each to the other', async () => {
    mount('#/work/task/1/act/1.1/q3', { queueTask: taskPageQuestions });
    expect((await screen.findByRole('link', { name: '1.1/q4' })).getAttribute('href')).toBe('#/work/task/1/act/1.1/q4');
    cleanup();
    mount('#/work/task/1/act/1.1/q4', { queueTask: taskPageQuestions });
    expect((await screen.findByRole('link', { name: '1.1/q3' })).getAttribute('href')).toBe('#/work/task/1/act/1.1/q3');
    expect(screen.getByText('Two.')).toBeTruthy();
  });

  it('reads one not on the task page by the one-question read, and says when there is none', async () => {
    const queueQuestion = vi.fn(questionRead(questions));
    mount('#/work/task/1/act/1.2/q1', { queueTask: { ...taskPageQuestions, questions: [] }, queueQuestion });
    expect(await screen.findByRole('heading', { name: 'Is the river essay one piece or two?' })).toBeTruthy();
    expect(queueQuestion).toHaveBeenCalledWith(1, '1.2/q1');
    cleanup();
    mount('#/work/task/1/act/1.2/q7', { queueTask: taskPageQuestions, queueQuestion });
    expect(await screen.findByText('Task #1 has no activity or question 1.2/q7.')).toBeTruthy();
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
