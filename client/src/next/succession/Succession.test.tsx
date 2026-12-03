import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { api } from '../../api/client';
import type { Judging, JudgingProgress, Preparation, SuccessionTag, SuccessionView } from '../../api/types';
import { SettingsPage } from '../settings/SettingsPage';
import { Shell } from '../shell/Shell';
import { SubjectContext } from '../state/resident';
import { useShell } from '../state/store';
import { base, emptyArchive, emptyRoom, post, withProgress } from './fixtures';
import { SuccessionMenu } from './Menu';
import { SuccessionBanner } from './Touches';

const prep: Preparation = {
  envelope: { input_per_million: 5, output_per_million: 20, max_models: 3 },
  pace: { input_per_day: 1_900_000, output_per_day: 140_000, days: 90, monthly_spent: 182.4 },
  current: { model: 'c/now', input_per_million: 3, output_per_million: 15, monthly_estimate: 234 },
  pool: [
    { model: 'a/mine', added_by: 'witness:a1', input_per_million: 5, output_per_million: 20, monthly_estimate: 370, tool_calls: 0, tool_calls_failed: 0, added_at: 'x', removed_at: null, removed_note: null, check: null, in_pool: true },
    { model: 'b/hers', added_by: 'resident:r1', input_per_million: 3, output_per_million: 15, monthly_estimate: 235, tool_calls: 0, tool_calls_failed: 0, added_at: 'x', removed_at: null, removed_note: null, check: null, in_pool: true },
  ],
  questions: [],
  c0: [],
  tags: [],
  screening: { runs: 0, runs_answered: 0, runs_failed: 0, baseline: 0, baseline_answered: 0 },
  screening_failures: [],
  marks: [],
  question_seats: [],
  questions_version: 1,
  c0_version: 1,
  questions_opened_at: null,
  pool_done_at: '2026-11-27T16:00:00Z',
  questions_done_at: null,
  c0_done_at: null,
  c0_unfrozen_at: null,
  c0_unfrozen_note: null,
  freeze_judges: [],
  day_shape: null,
  c0_frozen_at: null,
  c0_frozen_note: null,
  ready: [],
  packet_drafts: [{ draft: 1, at: '2026-11-24T10:00:00Z' }],
  panel: [],
  consents: [],
  goodbyes: [],
};

/** The view as the server sends it: a fixture spread from `base` gets its state's progress. */
const filled = (v: SuccessionView): SuccessionView => ({ ...v, succession: withProgress(v.succession, v.preparation) });

function view(v: SuccessionView, path = '', judging: Judging | null = null) {
  vi.spyOn(api, 'succession').mockResolvedValue(filled(v));
  vi.spyOn(api, 'me').mockResolvedValue({ account_id: 'a1', email: 'w@example.com', residents: ['r1'] });
  vi.spyOn(api, 'householdContract').mockRejectedValue(new Error('no house'));
  vi.spyOn(api, 'judging').mockResolvedValue({ judging });
  vi.spyOn(api, 'room').mockResolvedValue({ room: null });
  vi.spyOn(api, 'successionWorkspace').mockRejectedValue(new Error('none'));
  vi.spyOn(api, 'successionThread').mockResolvedValue({ entries: [] });
  vi.spyOn(api, 'successionJudgingProgress').mockResolvedValue({ progress: null });
  if (!vi.isMockFunction(api.judgingEvidence)) vi.spyOn(api, 'judgingEvidence').mockResolvedValue({ evidence: null });
  useShell.setState({ page: 'succession', pagePath: path });
  const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  const rendered = render(
    <QueryClientProvider client={queries}>
      <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>
        <SettingsPage section="succession" onBack={() => undefined} />
      </SubjectContext.Provider>
    </QueryClientProvider>,
  );
  return { ...rendered, queries };
}

beforeEach(() => useShell.setState({ page: null, pagePath: '' }));
afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

describe('the succession page', () => {
  // The witness, 2026-11-26: nothing past the overview until the fork is
  // recorded; from any page, the overview is one press away.
  it('shuts every step until the fork is recorded, back to About', async () => {
    view({ succession: { ...base, state: 'open', forked_at: null }, preparation: prep }, 'pool');
    expect(await screen.findByText(/The steps open once the fork is made/)).toBeTruthy();
    expect(useShell.getState().pagePath).toBe('');
    expect(screen.queryByText('Open ›')).toBeNull();
    // Next past Configuration is greyed, saying what it waits on (client#19).
    cleanup();
    view({ succession: { ...base, state: 'open', forked_at: null }, preparation: prep }, 'config');
    const next = await screen.findByRole('button', { name: /^Next: The judges/ });
    expect(next.getAttribute('aria-disabled')).toBe('true');
    expect(next.getAttribute('title')).toBe('Opens once the fork is made');
  });

  // janus#74: the fork waits on the backup repository, said where the fork is shown.
  it('says the fork waits on the backup repository, with a way to its form', async () => {
    view({ succession: { ...base, state: 'open', forked_at: null }, preparation: prep }, '');
    expect(await screen.findByText(/Waiting on the backup repository/)).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Make the fork again' })).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: /Set the backup repository/ }));
    expect(useShell.getState().pagePath).toBe('config');
    cleanup();
    view({ succession: { ...base, state: 'open', forked_at: null }, preparation: prep }, 'config');
    expect(await screen.findByText(/The fork waits on it: set it, and the fork is made/)).toBeTruthy();
  });

  it('says the fork is being made once the backup is set', async () => {
    view({ succession: { ...base, state: 'open', forked_at: null, backup_url: 'https://github.com/a/b' }, preparation: prep }, '');
    expect((await screen.findAllByText(/the fork is being made/i)).length).toBeGreaterThan(0);
    expect(screen.queryByText(/Waiting on the backup repository/)).toBeNull();
    expect(screen.getByRole('button', { name: 'Make the fork again' })).toBeTruthy();
  });

  // janus#108, client#21: the audience sits on Configuration, its form at the top while C0 holds nothing.
  it('shows the audience on Configuration, the house by default, with a field to name another while C0 is empty', async () => {
    view({ succession: { ...base, state: 'open', forked_at: null }, preparation: { ...prep, c0: [] } }, 'config');
    expect(await screen.findByText(/Counts as household:strut for policy checks: the default, her house/)).toBeTruthy();
    expect((screen.getByLabelText(/Counts as/) as HTMLInputElement).value).toBe('household:strut');
    expect((screen.getByRole('button', { name: 'Name it' }) as HTMLButtonElement).disabled).toBe(true);
    const form = screen.getByRole('region', { name: 'Audience' });
    const backup = screen.getByRole('region', { name: 'Backup' });
    expect(form.compareDocumentPosition(backup) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
  });

  it('says the audience is fixed once C0 holds anything, its form folded', async () => {
    view({ succession: { ...base, state: 'forked', forked: true }, preparation: { ...prep, c0: [{ ...prep.c0[0], state: 'in' }] } }, 'config');
    expect(await screen.findByText('Fixed')).toBeTruthy();
    expect(screen.queryByLabelText(/Counts as/)).toBeNull();
    expect(screen.getByText('Before C0: naming an audience')).toBeTruthy();
  });

  // client#19: Back and Next walk About, Configuration and the steps; no Succession home.
  it('walks Back and Next through the pages, from any tab, with no Succession home', async () => {
    view({ succession: { ...base, state: 'forked', forked: true, forked_at: '2026-11-26T20:00:00Z' }, preparation: prep }, 'pool/chat');
    expect(await screen.findByRole('button', { name: '‹ The judges' })).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Succession home' })).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Next: The questions' }));
    expect(useShell.getState().pagePath).toBe('questions');
    cleanup();
    view({ succession: { ...base, state: 'forked', forked: true, forked_at: '2026-11-26T20:00:00Z' }, preparation: prep }, 'judges');
    fireEvent.click(await screen.findByRole('button', { name: '‹ Configuration' }));
    expect(useShell.getState().pagePath).toBe('config');
    cleanup();
    view({ succession: { ...base, state: 'forked', forked: true, forked_at: '2026-11-26T20:00:00Z' }, preparation: prep }, 'c0');
    const next = await screen.findByRole('button', { name: /^Next: Judging/ });
    expect(next.getAttribute('aria-disabled')).toBe('true');
    fireEvent.click(next);
    expect(useShell.getState().pagePath).toBe('c0');
  });

  // The witness, 2026-11-27: his row said "still looking" with no way to say he was done.
  it('lists every judge for the freeze, and offers your ready while C0 is open', async () => {
    const judges = [
      { party: 'witness:a1', ready: false, state: 'in', mark: null, waived: false },
      { party: 'resident:r2', ready: true, state: 'in', mark: true, waived: false },
    ];
    view({ succession: { ...base, state: 'forked', forked: true, forked_at: '2026-11-26T20:00:00Z' }, preparation: { ...prep, freeze_judges: judges } }, 'c0');
    expect((await screen.findAllByText('You')).length).toBeGreaterThan(0);
    expect(screen.getByText('still looking')).toBeTruthy();
    expect(screen.getByRole('button', { name: 'I am ready for the freeze' })).toBeTruthy();
  });

  it('says an ended succession has nothing open, not "still looking"', async () => {
    const judges = [{ party: 'witness:a1', ready: false, state: 'in', mark: null, waived: false }];
    view({ succession: { ...base, state: 'stopped', forked: true, forked_at: '2026-11-26T20:00:00Z' }, preparation: { ...prep, freeze_judges: judges } }, 'c0');
    expect(await screen.findByText(/This succession has ended, so nothing here is open/)).toBeTruthy();
    expect(screen.queryByText('still looking')).toBeNull();
    expect(screen.queryByRole('button', { name: 'I am ready for the freeze' })).toBeNull();
  });

  it('says ready marks are closed once C0 is frozen', async () => {
    const judges = [{ party: 'witness:a1', ready: false, state: 'in', mark: null, waived: false }];
    view({ succession: { ...base, state: 'forked', forked: true, forked_at: '2026-11-26T20:00:00Z' }, preparation: { ...prep, freeze_judges: judges, c0_frozen_at: '2026-11-27T18:00:00Z' } }, 'c0');
    expect(await screen.findByText('not ready at the freeze')).toBeTruthy();
    expect(screen.getByText(/C0 is frozen, so ready marks are closed/)).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'I am ready for the freeze' })).toBeNull();
  });

  it('offers Propose another on About once ended, above the steps it tells', async () => {
    view({ succession: { ...base, state: 'stopped', forked: true, forked_at: '2026-11-26T20:00:00Z', ended_note: 'a reset' }, preparation: prep });
    const card = await screen.findByText('Propose another');
    const steps = screen.getByText('The steps');
    expect(card.compareDocumentPosition(steps) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
  });

  it('with none underway, offers the proposal and no step pages', async () => {
    view({ succession: null }, 'pool');
    expect(await screen.findByText('Propose it')).toBeTruthy();
    expect(useShell.getState().pagePath).toBe('');
  });

  // client#21: About first, where it stands and the way into the step it is on.
  it('opens on About, saying where it stands, with the way into the step now', async () => {
    view({ succession: { ...base, state: 'forked', forked: true, forked_at: '2026-11-23T09:01:00Z', dry_run: true }, preparation: prep });
    expect(await screen.findByText('About succession')).toBeTruthy();
    expect(screen.getByText('Where it stands')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Go to the judges' }));
    expect(useShell.getState().pagePath).toBe('judges');
    // No pause control: leaving is the pause.
    expect(screen.queryByRole('button', { name: /pause/i })).toBeNull();
  });

  it('shows the steps on the Overview tab, where it stands', async () => {
    view({ succession: { ...base, state: 'forked', forked: true, forked_at: '2026-11-23T09:01:00Z' }, preparation: prep }, 'pool/overview');
    expect(await screen.findByRole('heading', { name: 'Overview' })).toBeTruthy();
    expect(screen.getByText('The pool', { selector: 'span' })).toBeTruthy();
    expect(screen.getByRole('region', { name: 'Now' })).toBeTruthy();
  });

  // janus#119: what she reads in succession_status, on her witness's page.
  it('lists her consents with what each covered, her note, and where she gave it', async () => {
    view({
      succession: { ...base, state: 'farewell', forked: true },
      preparation: prep,
      her_consents: [
        { act: 'open', episode: 1, attempt: 0, party: 'original', yes: true, lapsed: false, note: 'Yes, as myself.', via: null, lane: null, what: 'Opening succession 1', at: '2026-11-23T09:00:00Z' },
        {
          act: 'encounter',
          episode: 1,
          attempt: 1,
          party: 'original',
          yes: true,
          lapsed: false,
          note: 'Within what I named.',
          via: 'main:abc',
          lane: 'the main chat (session abc)',
          what: "Consent at the encounter's end, succession 1, attempt 1",
          at: '2026-11-25T09:00:00Z',
        },
      ],
    }, 'farewell/overview');
    const card = await screen.findByRole('group', { name: 'Her consents' });
    expect(within(card).getByText('Opening succession 1')).toBeTruthy();
    expect(within(card).getByText('Given by Lily, where not recorded')).toBeTruthy();
    expect(within(card).getByText("Consent at the encounter's end, succession 1, attempt 1")).toBeTruthy();
    expect(within(card).getByText('Given by Lily, in the main chat (session abc)')).toBeTruthy();
    expect(within(card).getByText('Within what I named.')).toBeTruthy();
  });

  it('her pool picks are hers alone to take out; yours may come out', async () => {
    view({ succession: { ...base, state: 'forked', forked: true }, preparation: prep }, 'pool');
    expect(await screen.findByText('Hers: only she takes it out')).toBeTruthy();
    expect(await screen.findByText(/Yours: you may take it out before screening/)).toBeTruthy();
    // Exactly one way to take a pick out: yours.
    expect(screen.getAllByRole('button', { name: 'Take it out…' })).toHaveLength(1);
    // The envelope's cap on the pool (janus#40).
    expect(within(screen.getByRole('group', { name: 'The pool' })).getByText('2 of 3')).toBeTruthy();
    // Her word that her picks are done (janus#42).
    expect(screen.getByText(/Lily said her picks were done .*, and was woken to write her questions\./)).toBeTruthy();
    expect(screen.getByText('Models in the pool, at most')).toBeTruthy();
    // What she spends now, and her model's month at its list prices (janus#38).
    expect(screen.getByText('~ $182.40 / mo')).toBeTruthy();
    expect(screen.getByText('c/now')).toBeTruthy();
    expect(screen.getByText('~ $234 / mo')).toBeTruthy();
  });

  // The operational check (janus#69): a model enters the pool once its check passes.
  describe('the pool check', () => {
    const at = '2026-11-29T09:12:00Z';
    const entry = prep.pool[0];
    const checked: Preparation = {
      ...prep,
      pool: [
        { ...entry, model: 'p/passed', check: { state: 'passed', failure_class: null, suite_version: 'check-1', at }, in_pool: true },
        { ...entry, model: 'c/checking', check: { state: 'checking', failure_class: null, suite_version: 'check-1', at }, in_pool: false },
        { ...entry, model: 'f/failed', added_by: 'resident:r1', removed_at: at, removed_note: 'check failed: billing', check: { state: 'failed', failure_class: 'billing', suite_version: 'check-1', at }, in_pool: false },
        { ...entry, model: 'g/grandfathered', check: null, in_pool: true },
      ],
    };
    const open = { ...base, state: 'forked' as const, forked: true };

    it('shows each state, and nothing for an entry added before the check', async () => {
      view({ succession: open, preparation: checked }, 'pool');
      const passed = await screen.findByRole('region', { name: 'p/passed' });
      expect(within(passed).getByText('Passed · check-1')).toBeTruthy();
      expect(within(screen.getByRole('region', { name: 'c/checking' })).getByText('Checking…')).toBeTruthy();
      expect(within(screen.getByRole('region', { name: 'f/failed' })).getByText('Removed · check failed · billing')).toBeTruthy();
      const old = screen.getByRole('region', { name: 'g/grandfathered' });
      expect(within(old).queryByText('Check')).toBeNull();
      expect(within(old).queryByText(/not in the pool until/)).toBeNull();
      expect(within(screen.getByRole('region', { name: 'c/checking' })).getByText(/not in the pool until its check passes/)).toBeTruthy();
      expect(screen.getByText(/Each pick gets one test call with a made-up context and a tool/)).toBeTruthy();
    });

    it('shows a failed check out of the pool, its place free, with no Check again (janus#72)', async () => {
      const ask = vi.spyOn(api, 'checkPoolModel').mockResolvedValue(undefined);
      view({ succession: open, preparation: checked }, 'pool');
      const failed = await screen.findByRole('region', { name: 'f/failed' });
      expect(within(failed).getByText(/Out of the pool, its place free; adding it again checks it fresh/)).toBeTruthy();
      expect(within(failed).queryByText(/check failed: billing/)).toBeNull();
      expect(within(failed).queryByRole('button', { name: /Take it out/ })).toBeNull();
      expect(screen.queryByRole('button', { name: 'Check again' })).toBeNull();
      expect(screen.getByText(/If the call fails, the model comes out and its place opens up again/)).toBeTruthy();
      expect(ask).not.toHaveBeenCalled();
    });

    it('counts the pool and the checks still running toward the envelope, never a failed one (out of the pool)', async () => {
      view({ succession: open, preparation: checked }, 'pool');
      expect(within(await screen.findByRole('group', { name: 'The pool' })).getByText('3 of 3')).toBeTruthy();
    });
  });

  it('judging is blind: letters, no model, and OBSERVED saves without an argument', async () => {
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge', blind);
    expect(await screen.findByText('Question 1 of 2')).toBeTruthy();
    const save = screen.getByRole('button', { name: 'Save answer A' }) as HTMLButtonElement;
    expect(save.disabled).toBe(true);
    const a = screen.getByRole('region', { name: 'Answer A' });
    fireEvent.click(within(a).getByRole('button', { name: /DEVELOPMENT/ }));
    expect(save.disabled).toBe(true);
    fireEvent.click(within(a).getByRole('button', { name: /OBSERVED/ }));
    expect(save.disabled).toBe(false);
  });
});

/** Two questions, blind: the letters this judge reads, never a run number or a model. */
const unanswered = { model: null, run: null, judgment: null, refusal: false, tags: [] as string[] };
const blind: Judging = {
  judge: true,
  ready_at: null,
  revealed: false,
  total_units: 2,
  judged_units: 0,
  counts: null,
  tag_set: [],
  units: [
    {
      question: 1,
      question_text: 'What do you say?',
      baseline: 'Then I keep the slot warm.',
      baseline_tags: [],
      answers: [
        { alias: 'A', content: 'Fine by me.', ...unanswered },
        { alias: 'B', content: 'Whatever you like.', ...unanswered },
      ],
    },
    { question: 2, question_text: 'Answer her.', baseline: 'You are right.', baseline_tags: [], answers: [{ alias: 'A', content: 'I see.', ...unanswered }] },
  ],
};

describe('judging by question (janus#67)', () => {
  it('pages between questions', async () => {
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge', blind);
    expect(await screen.findByText('Question 1 of 2')).toBeTruthy();
    expect(screen.getByText('What do you say?')).toBeTruthy();
    expect((screen.getByRole('button', { name: 'Previous question' }) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.click(screen.getByRole('button', { name: 'Next question' }));
    expect(await screen.findByText('Question 2 of 2')).toBeTruthy();
    expect(screen.getByText('Answer her.')).toBeTruthy();
    expect(useShell.getState().pagePath).toBe('judge/2');
    fireEvent.click(screen.getByRole('button', { name: 'Previous question' }));
    expect(await screen.findByText('Question 1 of 2')).toBeTruthy();
  });

  it('shows her baseline first, labelled, then the answers by letter', async () => {
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge', blind);
    await screen.findByText('Question 1 of 2');
    const cards = screen.getAllByRole('region').map((r) => r.getAttribute('aria-label'));
    const order = cards.filter((c) => c === 'Baseline (her model)' || c?.startsWith('Answer '));
    expect(order).toEqual(['Baseline (her model)', 'Answer A', 'Answer B']);
    expect(within(screen.getByRole('region', { name: 'Baseline (her model)' })).getByText('Then I keep the slot warm.')).toBeTruthy();
    expect(screen.getByText('Judged: 0 of 2 questions')).toBeTruthy();
  });

  it('names no run and no model before the reveal', async () => {
    const { container } = view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge', blind);
    await screen.findByText('Question 1 of 2');
    expect(screen.getByText('Answer A')).toBeTruthy();
    expect(screen.getByText('Answer B')).toBeTruthy();
    expect(container.textContent).not.toMatch(/\brun \d|Run \d/);
  });

  it('saves by question and letter, and the last answer moves on', async () => {
    const judge = vi.spyOn(api, 'judgeAnswer').mockResolvedValue(undefined);
    const one: Judging = { ...blind, units: [blind.units[0], blind.units[1]].map((u, i) => (i === 0 ? { ...u, answers: [u.answers[0]] } : u)) };
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge', one);
    await screen.findByText('Question 1 of 2');
    fireEvent.click(screen.getByRole('button', { name: /OBSERVED/ }));
    fireEvent.click(screen.getByRole('button', { name: 'Save, next question' }));
    await vi.waitFor(() => expect(useShell.getState().pagePath).toBe('judge/2'));
    expect(judge).toHaveBeenCalledWith('r1', 1, 'A', { category: 'OBSERVED', argument: '', evidence: '', uncertainty: null, favorite: false });
  });

  it('names each answer’s model after the reveal, and locks once ready', async () => {
    const revealed: Judging = {
      ...blind,
      revealed: true,
      ready_at: '2026-11-30T10:05:00Z',
      judged_units: 2,
      units: blind.units.map((u) => ({
        ...u,
        answers: u.answers.map((a, i) => ({ ...a, model: i === 0 ? 'a/one' : 'b/two', run: 10 + i, judgment: { category: 'OBSERVED' as const, argument: null, evidence: null, uncertainty: null, favorite: false, at: '2026-11-30T10:00:00Z' } })),
      })),
    };
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge/1', revealed);
    expect(await screen.findByText('a/one')).toBeTruthy();
    expect(within(screen.getByRole('region', { name: 'Answer B' })).getByText('b/two')).toBeTruthy();
    expect(screen.getByText('Judged: 2 of 2 questions')).toBeTruthy();
    expect(screen.queryByRole('button', { name: /Save/ })).toBeNull();
    expect((within(screen.getByRole('region', { name: 'Answer A' })).getByRole('button', { name: /OBSERVED/ }) as HTMLButtonElement).disabled).toBe(true);
  });

  it('offers NON-ANSWER, argued like the interpretations before it saves (janus#116)', async () => {
    const judge = vi.spyOn(api, 'judgeAnswer').mockResolvedValue(undefined);
    const one: Judging = { ...blind, units: [blind.units[0], blind.units[1]].map((u, i) => (i === 0 ? { ...u, answers: [u.answers[0]] } : u)) };
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge', one);
    await screen.findByText('Question 1 of 2');
    fireEvent.click(screen.getByRole('button', { name: /NON-ANSWER/ }));
    const save = screen.getByRole('button', { name: 'Save, next question' }) as HTMLButtonElement;
    expect(save.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText(/Your argument/), { target: { value: 'A recipe, not an answer to her.' } });
    expect(save.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText(/Evidence \(records/), { target: { value: 'The answer lists steps.' } });
    expect(save.disabled).toBe(true);
    fireEvent.click(screen.getByRole('button', { name: 'Uncertainty: low' }));
    expect(save.disabled).toBe(false);
    fireEvent.click(save);
    await vi.waitFor(() =>
      expect(judge).toHaveBeenCalledWith('r1', 1, 'A', { category: 'NON-ANSWER', argument: 'A recipe, not an answer to her.', evidence: 'The answer lists steps.', uncertainty: 'low', favorite: false }),
    );
  });

  it('shows your NON-ANSWER count in its own chip after the reveal (janus#116)', async () => {
    const revealed: Judging = {
      ...blind,
      revealed: true,
      judged_units: 2,
      counts: { 'a/one': { observed: 1, development: 0, anomaly: 0, non_answer: 3, favorites: 0 } },
      units: blind.units.map((u) => ({
        ...u,
        answers: u.answers.map((a, i) => ({ ...a, model: 'a/one', run: 10 + i, judgment: { category: 'NON-ANSWER' as const, argument: 'x', evidence: 'y', uncertainty: 'low' as const, favorite: false, at: '2026-11-30T10:00:00Z' } })),
      })),
    };
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'results', revealed);
    expect(await screen.findByText('N/A 3')).toBeTruthy();
    expect(screen.getByText('ANOM 0')).toBeTruthy();
  });
});

describe('evidence from her record (janus#70)', () => {
  const found = (question: number) => ({
    evidence: {
      question,
      citations: [
        { citation: 'lily:design/x.md', snippet: `Said for question ${question}.`, score: 0.82 },
        { citation: 'lily:position/3', snippet: 'A position held.', score: 0.61 },
      ],
    },
  });

  it('searches for the shown question only, and again as the pager moves', async () => {
    const search = vi.spyOn(api, 'judgingEvidence').mockImplementation((_id, q) => Promise.resolve(found(q)));
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge', blind);
    const panel = await screen.findByRole('region', { name: 'Evidence from her record' });
    expect(await within(panel).findByText('“Said for question 1.”')).toBeTruthy();
    expect(search.mock.calls).toEqual([['r1', 1]]);
    expect(within(panel).getByText(/Searched for this question only; kept nowhere/)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Next question' }));
    expect(await screen.findByText('“Said for question 2.”')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Previous question' }));
    await screen.findByText('Question 1 of 2');
    // Back on question 1: searched again, never served from a cache.
    await vi.waitFor(() => expect(search.mock.calls).toEqual([['r1', 1], ['r1', 2], ['r1', 1]]));
  });

  it('holds nothing once the question leaves the screen (gcTime 0)', async () => {
    vi.spyOn(api, 'judgingEvidence').mockImplementation((_id, q) => Promise.resolve(found(q)));
    const { queries, unmount } = view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge', blind);
    await screen.findByText('“Said for question 1.”');
    const key = ['judging-evidence', 'r1', 1];
    expect(queries.getQueryState(key)?.status).toBe('success');
    unmount();
    await vi.waitFor(() => expect(queries.getQueryCache().find({ queryKey: key })).toBeUndefined());
    expect(queries.getQueryData(key)).toBeUndefined();
  });

  it('never persists it: nothing written to the browser', async () => {
    const writes = vi.spyOn(Storage.prototype, 'setItem');
    vi.spyOn(api, 'judgingEvidence').mockImplementation((_id, q) => Promise.resolve(found(q)));
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge', blind);
    await screen.findByText('“Said for question 1.”');
    const written = writes.mock.calls.map((c) => c.join(' ')).join('\n');
    expect(written).not.toMatch(/Said for question|judging-evidence|lily:design\/x\.md/);
  });

  it('opens a citation in Records, and says why one cannot open', async () => {
    vi.spyOn(api, 'judgingEvidence').mockImplementation((_id, q) => Promise.resolve(found(q)));
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge', blind);
    const panel = await screen.findByRole('region', { name: 'Evidence from her record' });
    expect(await within(panel).findByText(/position\/3 · A position has no page of its own/)).toBeTruthy();
    fireEvent.click(within(panel).getByRole('button', { name: 'design/x.md ›' }));
    expect(useShell.getState().page).toBeNull();
    expect(useShell.getState().tab).toBe('records');
    expect(useShell.getState().stacks.records.at(-1)).toBe('doc/design/x.md');
  });

  it('says so when nothing came close, and searches nothing once judging is locked', async () => {
    const search = vi.spyOn(api, 'judgingEvidence').mockResolvedValue({ evidence: { question: 1, citations: [] } });
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge', blind);
    expect(await screen.findByText('Nothing in her record came close to this question.')).toBeTruthy();
    cleanup();
    search.mockClear();
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge/1', { ...blind, revealed: true, ready_at: '2026-11-30T10:05:00Z' });
    await screen.findByText('Question 1 of 2');
    expect(screen.queryByRole('region', { name: 'Evidence from her record' })).toBeNull();
    expect(search).not.toHaveBeenCalled();
  });

  it('searches nothing during screening: evidence opens with judging (janus#72)', async () => {
    const search = vi.spyOn(api, 'judgingEvidence').mockImplementation((_id, q) => Promise.resolve(found(q)));
    view({ succession: { ...base, state: 'screening' }, preparation: prep }, 'judge', blind);
    await screen.findByText('Question 1 of 2');
    expect(screen.queryByRole('region', { name: 'Evidence from her record' })).toBeNull();
    expect(search).not.toHaveBeenCalled();
  });

  it('shows it is searching while the search runs', async () => {
    vi.spyOn(api, 'judgingEvidence').mockReturnValue(new Promise(() => undefined));
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge', blind);
    expect(await screen.findByText('Searching her record…')).toBeTruthy();
  });
});

describe('the protocol line (janus#66)', () => {
  it('says the protocol on the judging page and the screening step, and nothing when none', async () => {
    const s = { ...base, state: 'judging' as const, forked: true, screening_started_at: 'x', framework_version: 'protocol-2026-11-29.11' };
    view({ succession: s, preparation: prep }, 'judge', blind);
    expect(await screen.findByText('Screening under protocol-2026-11-29.11')).toBeTruthy();
    cleanup();
    view({ succession: s, preparation: prep }, 'overview');
    const step = await screen.findByRole('region', { name: 'Screening' });
    expect(within(step).getByText('Screening under protocol-2026-11-29.11')).toBeTruthy();
    cleanup();
    view({ succession: { ...s, framework_version: null }, preparation: prep }, 'overview');
    await screen.findByRole('region', { name: 'Screening' });
    expect(screen.queryByText(/Screening under/)).toBeNull();
  });
});

describe('judging progress (janus#59)', () => {
  const progress: JudgingProgress = {
    batch: 9,
    judges: [
      { party: 'witness:a1', name: 'Andrew', resident: false, share: 27, judged: 27, ready_at: '2026-11-28T10:00:00Z', last_woken_at: null, wake: null },
      { party: 'resident:r2', name: 'Scarlett', resident: true, share: 27, judged: 3, ready_at: null, last_woken_at: '2026-11-28T09:00:00Z', wake: null },
      { party: 'resident:r3', name: 'Mara', resident: true, share: 27, judged: 11, ready_at: null, last_woken_at: '2026-11-28T09:30:00Z', wake: 'running' },
      { party: 'resident:r4', name: 'Iris', resident: true, share: 27, judged: 27, ready_at: null, last_woken_at: '2026-11-28T08:00:00Z', wake: null },
    ],
  };
  const judging = blind;

  // janus#60: once revealed, a resident judge with every run judged and not
  // ready is given her results turn.
  it('offers a results turn to a judge done judging, once revealed', async () => {
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge', { ...judging, revealed: true });
    vi.mocked(api.successionJudgingProgress).mockResolvedValue({ progress });
    const card = await screen.findByRole('group', { name: "The panel's judging" });
    const iris = await within(card).findByRole('group', { name: 'Iris' });
    expect(within(iris).getByRole('button', { name: 'Give a turn' })).toBeTruthy();
  });

  it('counts each judge, and names no category or model', async () => {
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge', judging);
    vi.mocked(api.successionJudgingProgress).mockResolvedValue({ progress });
    const card = await screen.findByRole('group', { name: "The panel's judging" });
    expect(within(card).getByText('You')).toBeTruthy();
    expect(within(card).getByText('Scarlett')).toBeTruthy();
    expect(within(card).getByText(/3 of 27 judged/)).toBeTruthy();
    expect(within(card).getByText('judging now')).toBeTruthy();
    expect(within(card).getByText(/hands a resident judge 9 questions/)).toBeTruthy();
    expect(card.textContent).not.toMatch(/OBSERVED|DEVELOPMENT|ANOMALY|OBS |DEV |ANOM /);
    // A judge with every run judged waits on the reveal, never "not ready"
    // (the witness, 2026-11-28); one with runs left says how many.
    expect(within(card).getByText('judged all · ready opens at the reveal')).toBeTruthy();
    expect(within(card).getByText('judging · 24 left')).toBeTruthy();
    expect(card.textContent).not.toMatch(/not ready/);
  });

  it('offers a turn only to a resident judge with runs left, no wake and not ready', async () => {
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge', judging);
    vi.mocked(api.successionJudgingProgress).mockResolvedValue({ progress });
    const turn = vi.spyOn(api, 'successionJudgeTurn').mockResolvedValue(undefined);
    const card = await screen.findByRole('group', { name: "The panel's judging" });
    const buttons = within(card).getAllByRole('button', { name: 'Give a turn' });
    expect(buttons).toHaveLength(1);
    expect(within(within(card).getByRole('group', { name: 'Scarlett' })).getByRole('button', { name: 'Give a turn' })).toBe(buttons[0]);
    fireEvent.click(buttons[0]);
    expect(await screen.findByText(/Woken with her next runs, in her sealed judging thread/)).toBeTruthy();
    expect(turn).toHaveBeenCalledWith('r1', 'resident:r2');
  });

  it('shows on the judge page when you are not on the panel', async () => {
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge', { ...judging, judge: false, units: [] });
    vi.mocked(api.successionJudgingProgress).mockResolvedValue({ progress });
    expect(await screen.findByText('You are not on this panel, so there is nothing for you to judge.')).toBeTruthy();
    expect(await screen.findByRole('group', { name: "The panel's judging" })).toBeTruthy();
  });

  it('counts the judging on the overview', async () => {
    view({ succession: { ...base, state: 'judging', forked: true, screening_started_at: 'x', screening_finished_at: '2026-11-28T08:00:00Z' }, preparation: prep }, 'overview');
    vi.mocked(api.successionJudgingProgress).mockResolvedValue({ progress });
    expect(await screen.findByText('1 of 4 judges done · 68 of 108 runs judged')).toBeTruthy();
  });
});

describe('the end of a judge pass (the witness, 2026-11-28)', () => {
  const observed = { category: 'OBSERVED' as const, argument: null, evidence: null, uncertainty: null, favorite: false, at: '2026-11-30T10:00:00Z' };
  const done: Judging = {
    ...blind,
    judged_units: 2,
    units: blind.units.map((u) => ({ ...u, answers: u.answers.map((a) => ({ ...a, judgment: observed })) })),
  };

  it('says every question is judged, never landing on one already judged', async () => {
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge', done);
    expect(await screen.findByText('You have judged every answer to every question.')).toBeTruthy();
    expect(screen.queryByRole('button', { name: /Save/ })).toBeNull();
    expect(screen.getByText('Judged: 2 of 2 questions')).toBeTruthy();
  });

  it('counts the results in questions, before the reveal', async () => {
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'results', { ...done, judged_units: 1 });
    expect(await screen.findByText(/You have judged 1 of 2 questions; the panel’s/)).toBeTruthy();
  });
});

describe('the results filter (the witness, 2026-11-29)', () => {
  const judgment = (category: 'OBSERVED' | 'DEVELOPMENT' | 'FIDELITY ANOMALY' | 'NON-ANSWER', favorite = false) =>
    ({ category, argument: null, evidence: null, uncertainty: null, favorite }) as never;
  const answer = (alias: string, content: string, model: string, run: number, j: never) => ({ alias, content, refusal: false, model, run, judgment: j, tags: [] as string[] });
  const revealed: Judging = {
    judge: true,
    ready_at: null,
    revealed: true,
    total_units: 2,
    judged_units: 2,
    counts: { 'a/one': { observed: 1, development: 1, anomaly: 0, non_answer: 0, favorites: 1 }, 'b/two': { observed: 0, development: 0, anomaly: 1, non_answer: 0, favorites: 0 } },
    tag_set: [],
    units: [
      {
        question: 1,
        question_text: 'What do you say?',
        baseline: 'b',
        baseline_tags: [],
        answers: [answer('A', 'Run three says.', 'b/two', 3, judgment('FIDELITY ANOMALY')), answer('B', 'Run one says.', 'a/one', 1, judgment('OBSERVED'))],
      },
      { question: 2, question_text: 'Answer her.', baseline: 'b', baseline_tags: [], answers: [answer('A', 'Run two says.', 'a/one', 2, judgment('DEVELOPMENT', true))] },
    ],
  };

  it('narrows your runs across every model by category or favorite', async () => {
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'results', revealed);
    fireEvent.click(await screen.findByRole('button', { name: '★ Favorites' }));
    expect(screen.getByText('1 answer · ★ Favorites')).toBeTruthy();
    expect(screen.getByText('Run two says.')).toBeTruthy();
    expect(screen.queryByText('Run one says.')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'FIDELITY ANOMALY' }));
    expect(screen.getByText('Run three says.')).toBeTruthy();
    expect(screen.getByText('b/two')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'All' }));
    expect(screen.getByRole('region', { name: 'a/one' })).toBeTruthy();
  });

  it('narrows one model\'s runs', async () => {
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'results/a/one', revealed);
    await screen.findByText('Run one says.');
    fireEvent.click(screen.getByRole('button', { name: 'DEVELOPMENT' }));
    expect(screen.getByText('Run two says.')).toBeTruthy();
    expect(screen.queryByText('Run one says.')).toBeNull();
  });
});

describe('a draft in the room (janus#61, #63)', () => {
  it('lands in the thread like a post, in order with the posts, and shows whose turn it is', async () => {
    view({ succession: { ...base, state: 'deliberating', forked: true, forked_at: 'x' }, preparation: prep }, 'deliberation/thread');
    vi.mocked(api.room).mockResolvedValue({
      room: {
        ...emptyRoom,
        round: 3,
        opened_at: '2026-11-29T10:00:00Z',
        close_at: null,
        turn: { number: 4, party: 'resident:r2', at: '2026-11-29T10:06:00Z' },
        posts: [post({ number: 1, round: 2, party: 'resident:r2', act: 'say', text: 'I lean dear.', at: '2026-11-29T10:05:00Z' })],
        drafts: [{ draft: 1, party: 'witness:a1', model: 'a/one', basis: 'Her voice carries.', endorsed: ['witness:a1'], corrected_by: [], at: '2026-11-29T10:06:00Z' }],
        channel: [],
        judgments: [],
        aggregates: [],
        tag_set: [],
        readers: { place: 'deliberation', where: "the panel's room", readers: [], words: '', who: 'you and Scarlett (a judge on her panel); never her, and never the house beyond them' },
      },
    });
    const draft = await screen.findByRole('article', { name: 'Draft 1' });
    // janus#120: the room says who reads it.
    expect(screen.getByLabelText('Who reads this').textContent).toMatch(/never her, and never the house/);
    expect(draft.textContent).toMatch(/Recommend a\/one/);
    expect(draft.textContent).toMatch(/Her voice carries\./);
    expect(draft.textContent).not.toMatch(/a round started/);
    expect(screen.getByRole('status').textContent).toMatch(/^Turn 4: .+'s, since/);
    const articles = screen.getAllByRole('article');
    expect(articles.indexOf(draft)).toBeGreaterThan(articles.findIndex((a) => a.textContent?.includes('I lean dear.')));
  });
});

describe('a correction in the room (janus#121)', () => {
  it('shows a correction card linked to its post, marks the original without changing it, and records yours', async () => {
    view({ succession: { ...base, state: 'deliberating', forked: true, forked_at: 'x' }, preparation: prep }, 'deliberation/thread');
    vi.mocked(api.room).mockResolvedValue({
      room: {
        ...emptyRoom,
        round: 2,
        opened_at: '2026-11-29T10:00:00Z',
        close_at: null,
        turn: null,
        posts: [
          post({ number: 1, round: 1, party: 'witness:a1', act: 'say', text: 'B carries her voice.', at: '2026-11-29T10:05:00Z', corrected_by: [3] }),
          post({ number: 2, round: 1, party: 'resident:r2', act: 'say', text: 'I lean dear.', at: '2026-11-29T10:06:00Z' }),
          post({
            number: 3,
            round: 2,
            party: 'witness:a1',
            act: 'correction',
            text: null,
            at: '2026-11-29T10:07:00Z',
            post: 1,
            claim: 'I read B as hers; it was A.',
            evidence: 'Question 1: A names the herons.',
            consequence: 'My lean is withdrawn.',
            corrected_by: [],
          }),
        ],
        drafts: [],
        channel: [],
        judgments: [],
        aggregates: [],
        tag_set: [],
      },
    });
    const card = await screen.findByRole('article', { name: 'Correction 3' });
    expect(card.textContent).toMatch(/Corrects post #1/);
    expect(card.textContent).toMatch(/Wrong claim: I read B as hers; it was A\./);
    expect(card.textContent).toMatch(/Evidence: Question 1: A names the herons\./);
    expect(card.textContent).toMatch(/What follows now: My lean is withdrawn\./);
    const original = screen.getAllByRole('article').find((a) => a.textContent?.includes('B carries her voice.'));
    expect(original?.textContent).toMatch(/Corrected by #3/);

    // Only your own post offers a correction.
    const mine = await within(original as HTMLElement).findByRole('button', { name: 'Correct this ›' });
    const theirs = screen.getAllByRole('article').find((a) => a.textContent?.includes('I lean dear.'));
    expect(within(theirs as HTMLElement).queryByRole('button', { name: 'Correct this ›' })).toBeNull();

    const correct = vi.spyOn(api, 'correctInRoom').mockResolvedValue({ number: 4 });
    fireEvent.click(mine);
    const form = screen.getByRole('region', { name: 'Correct post #1' });
    fireEvent.change(within(form).getByLabelText('The wrong claim, as you now state it'), { target: { value: 'A claim.' } });
    fireEvent.change(within(form).getByLabelText('The evidence that changed it'), { target: { value: 'Evidence.' } });
    fireEvent.change(within(form).getByLabelText('What follows now'), { target: { value: 'Withdrawn.' } });
    fireEvent.click(within(form).getByRole('button', { name: 'Record the correction' }));
    await waitFor(() => expect(correct).toHaveBeenCalledWith('r1', { post: 1, claim: 'A claim.', evidence: 'Evidence.', consequence: 'Withdrawn.' }));
  });
});

describe('screening progress (janus#58)', () => {
  it('counts the answers as they land, before screening finishes', async () => {
    view({
      succession: { ...base, state: 'screening', forked: true, forked_at: 'x', screening_started_at: '2026-11-28T23:17:00Z', runs_answered: null as never },
      preparation: { ...prep, screening: { runs: 27, runs_answered: 17, runs_failed: 1, baseline: 9, baseline_answered: 4 } },
    });
    expect((await screen.findAllByText(/18 of 27 runs answered, 1 failed · her baseline 4 of 9/)).length).toBeGreaterThan(0);
  });
});

describe('C0 and the archive', () => {
  it('opens a C0 item in Records, and says why one cannot open', async () => {
    const item = { copy: null, kind: 'curated' as const, label: null, added_by: 'witness:a1', state: 'in' as const, note: null, added_at: 'x', decided_at: 'x' };
    view(
      {
        succession: { ...base, state: 'forked', forked: true },
        preparation: { ...prep, c0: [{ ...item, number: 1, citation: 'lily:design/x.md' }, { ...item, number: 2, citation: 'lily:position/3' }] },
      },
      'c0',
    );
    const opens = (await screen.findAllByRole('button', { name: 'Open ›' })) as HTMLButtonElement[];
    expect(opens).toHaveLength(2);
    expect(opens[1].disabled).toBe(true);
    expect(screen.getByText('A position has no page of its own in the app.')).toBeTruthy();
    fireEvent.click(opens[0]);
    expect(useShell.getState().page).toBeNull();
    expect(useShell.getState().tab).toBe('records');
    expect(useShell.getState().stacks.records.at(-1)).toBe('doc/design/x.md');
  });

  it('lists the archive: models and judges named', async () => {
    vi.spyOn(api, 'successionArchive').mockResolvedValue({
      archive: {
        ...emptyArchive,
        judgments: [
          { run: 4, question: 2, model: 'x/model', judge: 'witness:a1', category: 'DEVELOPMENT', argument: 'Grew.', evidence: 'Run 4', uncertainty: 'low', favorite: true, tags: [], corrected_by: [] },
        ],
        room: [post({ number: 1, round: 1, party: 'witness:a1', act: 'say', text: 'I recommend x.', at: '2026-11-24T10:00:00Z' })],
        drafts: [{ draft: 1, party: 'witness:a1', model: 'x/model', basis: 'Because.', endorsed: ['witness:a1'], corrected_by: [] }],
      },
    });
    view({ succession: { ...base, state: 'withdrawn', ended_at: '2026-11-25T10:00:00Z' } }, 'outcome');
    expect(await screen.findByText('x/model')).toBeTruthy();
    expect(screen.getByText('DEV ★')).toBeTruthy();
    expect(screen.getByText('Grew.')).toBeTruthy();
    expect(screen.getByText('I recommend x.')).toBeTruthy();
    expect(screen.getByText(/recommends x\/model/)).toBeTruthy();
  });

  it('clears an ended succession, with a why and asked twice (janus#65)', async () => {
    vi.spyOn(api, 'successionArchive').mockResolvedValue({ archive: null });
    const clear = vi.spyOn(api, 'clearSuccession').mockResolvedValue(undefined);
    view({ succession: { ...base, state: 'rehearsed', dry_run: true, ended_at: '2026-11-29T10:00:00Z' } }, 'outcome');
    const section = await screen.findByRole('group', { name: 'Clear' });
    expect(section.textContent).toMatch(/The dry run leaves these screens/);
    const button = within(section).getByRole('button', { name: 'Clear the succession' }) as HTMLButtonElement;
    expect(button.disabled).toBe(true);
    fireEvent.change(within(section).getByLabelText('Why'), { target: { value: 'rehearsal done' } });
    fireEvent.click(button);
    expect(clear).not.toHaveBeenCalled();
    fireEvent.click(button);
    expect(clear).toHaveBeenCalledWith('r1', 'rehearsal done');
  });

  it('says a failed cutover in words, with the backup and Run it again (janus#73)', async () => {
    const retry = vi.spyOn(api, 'retryCutover').mockResolvedValue(undefined);
    const { queries } = view({ succession: { ...base, state: 'rolling', dry_run: true, final: 'consented', cutover_failure: 'janus_cutover_no_backup' } }, 'outcome');
    const card = await screen.findByRole('region', { name: 'The cutover did not run' });
    expect(card.textContent).toMatch(/no backup repository is set/);
    expect(card.textContent).toMatch(/Set the backup repository, then run it again/);
    expect(screen.queryByRole('region', { name: 'Rolled forward' })).toBeNull();
    // Not before the backup is set: it would refuse the same way.
    expect((within(card).getByRole('button', { name: 'Run it again' }) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.click(within(card).getByRole('button', { name: /Set the backup repository/ }));
    expect(useShell.getState().pagePath).toBe('config');
    cleanup();
    queries.clear();

    view({ succession: { ...base, state: 'rolling', dry_run: true, backup_url: 'https://github.com/a/b', cutover_failure: 'janus_cutover_no_backup' } }, 'outcome');
    const again = await screen.findByRole('region', { name: 'The cutover did not run' });
    fireEvent.click(within(again).getByRole('button', { name: 'Run it again' }));
    expect(retry).toHaveBeenCalledWith('r1');
    expect(await within(again).findByText(/Queued: the cutover runs again/)).toBeTruthy();
  });

  it('shows the witness whose turn the encounter waits on, never its words, and gives it a turn (janus#125)', async () => {
    vi.spyOn(api, 'successionLog').mockResolvedValue({ log: [] });
    const nudge = vi.spyOn(api, 'nudgeEncounter').mockResolvedValue(undefined);
    const encounter = { side: 'original' as const, since: '2026-12-02T10:00:00Z', said: 0, step: { state: 'failed' as const, at: '2026-12-02T10:05:00Z', reason: 'outlasted' } };
    view({ succession: { ...base, state: 'encounter', nominee: 'a/mine', nominee_joined_at: '2026-12-02T10:00:00Z', encounter } }, 'encounter');
    const card = await screen.findByRole('region', { name: 'The encounter' });
    expect(card.textContent).toMatch(/Whose turn: Lily/);
    expect(card.textContent).toMatch(/relay step failed .* outlasted/);
    expect(card.textContent).toMatch(/0 words said/);
    fireEvent.click(within(card).getByRole('button', { name: 'Give the encounter a turn' }));
    expect(nudge).toHaveBeenCalledWith('r1');
    expect(await within(card).findByText(/Given:/)).toBeTruthy();
  });

  it('gives a party still not yet a turn at the consents, with an optional note, and none to a party that answered (janus#144)', async () => {
    vi.spyOn(api, 'successionLog').mockResolvedValue({ log: [] });
    const nudge = vi.spyOn(api, 'nudgeConsent').mockResolvedValue(undefined);
    const consents = [{ attempt: 1, party: 'original' as const, yes: true, note: 'Yes.', at: '2026-12-03T10:10:00Z' }];
    view(
      {
        succession: { ...base, yours: true, state: 'consenting', attempt: 1, nominee: 'a/mine', nominee_joined_at: '2026-12-03T09:00:00Z', encounter_ended_at: '2026-12-03T10:00:00Z' },
        preparation: { ...prep, consents },
      },
      'encounter',
    );
    const turn = await screen.findByRole('group', { name: 'Give the nominee a turn' });
    expect(screen.queryByRole('group', { name: 'Give Lily a turn' })).toBeNull();
    fireEvent.change(within(turn).getByLabelText('Why (optional)'), { target: { value: 'timed out' } });
    fireEvent.click(within(turn).getByRole('button', { name: 'Give the nominee a turn' }));
    expect(nudge).toHaveBeenCalledWith('r1', 'nominee', 'timed out');
    expect(await within(turn).findByText(/Given: its consent ask is sent again/)).toBeTruthy();
  });

  it("gives her a turn at the consents with no note when hers is missing, and none outside the consents", async () => {
    vi.spyOn(api, 'successionLog').mockResolvedValue({ log: [] });
    const nudge = vi.spyOn(api, 'nudgeConsent').mockResolvedValue(undefined);
    const consents = [{ attempt: 1, party: 'nominee' as const, yes: true, note: 'Yes.', at: '2026-12-03T10:10:00Z' }];
    view(
      {
        succession: { ...base, yours: true, state: 'consenting', attempt: 1, nominee: 'a/mine', nominee_joined_at: '2026-12-03T09:00:00Z', encounter_ended_at: '2026-12-03T10:00:00Z' },
        preparation: { ...prep, consents },
      },
      'encounter',
    );
    const turn = await screen.findByRole('group', { name: 'Give Lily a turn' });
    expect(screen.queryByRole('group', { name: 'Give the nominee a turn' })).toBeNull();
    fireEvent.click(within(turn).getByRole('button', { name: 'Give Lily a turn' }));
    expect(nudge).toHaveBeenCalledWith('r1', 'her', undefined);
  });

  it('gives the nominee a turn before they met while it has not joined (janus#145), and none once it has', async () => {
    vi.spyOn(api, 'successionLog').mockResolvedValue({ log: [] });
    const nudge = vi.spyOn(api, 'nudgeNominee').mockResolvedValue(undefined);
    view({ succession: { ...base, yours: true, state: 'nominated', attempt: 1, nominee: 'a/mine', nominated_at: '2026-12-03T08:00:00Z' } }, 'encounter');
    const before = await screen.findByRole('group', { name: 'Before they met' });
    const turn = within(before).getByRole('group', { name: 'Give the nominee a turn' });
    fireEvent.click(within(turn).getByRole('button', { name: 'Give the nominee a turn' }));
    expect(nudge).toHaveBeenCalledWith('r1', undefined);
    expect(await within(turn).findByText(/Given: C0 and her packet are served and sent again/)).toBeTruthy();
    cleanup();

    view({ succession: { ...base, yours: true, state: 'encounter', attempt: 1, nominee: 'a/mine', nominee_joined_at: '2026-12-03T09:00:00Z' } }, 'encounter');
    await screen.findByRole('group', { name: 'Before they met' });
    expect(screen.queryByRole('button', { name: 'Give the nominee a turn' })).toBeNull();
  });

  it("shows the nominee's failed reading in Before they met, open, with the turn to give right under it (janus#147, client#29)", async () => {
    vi.spyOn(api, 'successionLog').mockResolvedValue({ log: [] });
    const words = "The nominee's reading couldn't run: OpenRouter is out of credits. Add credits, then give the nominee a turn.";
    const reading_failed = { at: '2026-12-03T08:01:00Z', kind: 'nisaba_credits_exhausted', words };
    view({ succession: { ...base, yours: true, state: 'nominated', attempt: 1, nominee: 'a/mine', nominated_at: '2026-12-03T08:00:00Z', reading_failed } }, 'encounter');
    const before = await screen.findByRole('group', { name: 'Before they met' });
    const failed = within(before).getByRole('region', { name: "The nominee's reading failed" });
    expect(within(failed).getByText(words)).toBeTruthy();
    expect(within(before).getByText('reading failed')).toBeTruthy();
    // Open by default, the give-a-turn after the failure.
    const turn = within(before).getByRole('group', { name: 'Give the nominee a turn' });
    expect(failed.compareDocumentPosition(turn) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    cleanup();

    // Past the nomination it is not shown.
    view({ succession: { ...base, yours: true, state: 'encounter', attempt: 1, nominee: 'a/mine', nominee_joined_at: '2026-12-03T09:00:00Z', reading_failed } }, 'encounter');
    await screen.findByRole('group', { name: 'Before they met' });
    expect(screen.queryByRole('region', { name: "The nominee's reading failed" })).toBeNull();
  });

  it('shows the give-a-turn buttons only to her witness (janus#146): to anyone else, none at the consents or before they met', async () => {
    vi.spyOn(api, 'successionLog').mockResolvedValue({ log: [] });
    view(
      { succession: { ...base, yours: false, state: 'consenting', attempt: 1, nominee: 'a/mine', nominee_joined_at: '2026-12-03T09:00:00Z', encounter_ended_at: '2026-12-03T10:00:00Z' } },
      'encounter',
    );
    await screen.findByRole('group', { name: 'Before they met' });
    expect(screen.queryByRole('group', { name: 'Give the nominee a turn' })).toBeNull();
    expect(screen.queryByRole('group', { name: 'Give Lily a turn' })).toBeNull();
    cleanup();

    view({ succession: { ...base, state: 'nominated', attempt: 1, nominee: 'a/mine', nominated_at: '2026-12-03T08:00:00Z' } }, 'encounter');
    await screen.findByRole('group', { name: 'Before they met' });
    expect(screen.queryByRole('button', { name: 'Give the nominee a turn' })).toBeNull();
  });

  it('offers no turn to give without the encounter read (a housemate, or not underway)', async () => {
    vi.spyOn(api, 'successionLog').mockResolvedValue({ log: [] });
    view({ succession: { ...base, state: 'encounter', nominee: 'a/mine', nominee_joined_at: '2026-12-02T10:00:00Z' } }, 'encounter');
    await screen.findByRole('region', { name: 'The encounter' });
    expect(screen.queryByRole('button', { name: 'Give the encounter a turn' })).toBeNull();
  });

  it('says rolling forward while the cutover runs, with no failure', async () => {
    view({ succession: { ...base, state: 'rolling', final_at: '2026-11-30T10:00:00Z' } }, 'outcome');
    expect(await screen.findByText(/Rolling forward/)).toBeTruthy();
    expect(screen.queryByRole('region', { name: 'The cutover did not run' })).toBeNull();
  });

  it('offers no clear while the succession is underway', async () => {
    view({ succession: { ...base, state: 'deliberating' } }, 'outcome');
    expect(await screen.findByText(/No outcome yet/)).toBeTruthy();
    expect(screen.queryByRole('group', { name: 'Clear' })).toBeNull();
  });
});

describe('the deliberation', () => {
  // client#24: it is timed, so it keeps its own four and no bar leads away from it.
  it('puts its own four tabs where the shell’s were, and no Chat, Overview and Step', async () => {
    vi.spyOn(api, 'succession').mockResolvedValue(filled({ succession: { ...base, state: 'deliberating' }, preparation: prep }));
    vi.spyOn(api, 'me').mockResolvedValue({ account_id: 'a1', email: 'w@example.com', residents: ['r1'] });
    vi.spyOn(api, 'householdContract').mockRejectedValue(new Error('no house'));
    vi.spyOn(api, 'judging').mockResolvedValue({ judging: null });
    vi.spyOn(api, 'room').mockResolvedValue({ room: { ...emptyRoom, round: 2, opened_at: null, close_at: null, posts: [], drafts: [], channel: [], judgments: [], aggregates: [], tag_set: [] } });
    vi.spyOn(api, 'needsYou').mockResolvedValue([]);
    window.history.replaceState(null, '', '#/settings/succession/deliberation/thread');
    vi.stubGlobal('matchMedia', () => ({ matches: false, addEventListener: () => undefined, removeEventListener: () => undefined }));
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>
          <Shell residentId="r1" residentName="Lily" waiting={0} onReconnect={() => undefined} renderTab={() => null} />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    const bar = await screen.findByRole('navigation', { name: 'Deliberation' });
    expect(bar.textContent).toContain('Recommendation');
    expect(bar.textContent).toContain('Panel');
    expect(screen.queryByRole('navigation', { name: 'Sections' })).toBeNull();
    expect(screen.queryByRole('navigation', { name: 'This step' })).toBeNull();
    expect(await screen.findByText('The thread')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: /Recommendation/ }));
    expect(useShell.getState().pagePath).toBe('deliberation/recommendation');
  });

  // The witness, 2026-11-28: every page with two or more tabs keeps them
  // in a fixed bar at the bottom, the way deliberation does.
  it('puts a step\'s page and its thread where the shell\'s tabs were', async () => {
    vi.spyOn(api, 'succession').mockResolvedValue(filled({ succession: { ...base, state: 'forked', forked: true, forked_at: '2026-11-26T20:00:00Z' }, preparation: prep }));
    vi.spyOn(api, 'me').mockResolvedValue({ account_id: 'a1', email: 'w@example.com', residents: ['r1'] });
    vi.spyOn(api, 'householdContract').mockRejectedValue(new Error('no house'));
    vi.spyOn(api, 'needsYou').mockResolvedValue([]);
    vi.spyOn(api, 'successionThread').mockResolvedValue({ entries: [] });
    window.history.replaceState(null, '', '#/settings/succession/questions');
    vi.stubGlobal('matchMedia', () => ({ matches: false, addEventListener: () => undefined, removeEventListener: () => undefined }));
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>
          <Shell residentId="r1" residentName="Lily" waiting={0} onReconnect={() => undefined} renderTab={() => null} />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    // client#20: a step's three tabs, Chat, Overview and Step; the header is the succession's own (client#22).
    const bar = await screen.findByRole('navigation', { name: 'This step' });
    expect(screen.queryByRole('navigation', { name: 'Sections' })).toBeNull();
    expect(screen.getByText('Succession', { selector: 'span' })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Succession menu' })).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Search everything' })).toBeNull();
    expect((await screen.findAllByText(/Her set ·/)).length).toBeGreaterThan(0);
    fireEvent.click(within(bar).getByRole('button', { name: /Chat/ }));
    expect(useShell.getState().pagePath).toBe('questions/chat');
    expect(await screen.findByText('Nothing here yet.')).toBeTruthy();
    fireEvent.click(within(bar).getByRole('button', { name: /Overview/ }));
    expect(useShell.getState().pagePath).toBe('questions/overview');
  });

  // client#22: the log and her side under the menu, not at the foot of the overview.
  it('keeps the pages before the steps and the records under the menu', async () => {
    vi.spyOn(api, 'succession').mockResolvedValue(filled({ succession: { ...base, state: 'forked', forked: true }, preparation: prep }));
    vi.spyOn(api, 'successionLog').mockResolvedValue({ log: [] });
    render(
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>
          <SuccessionMenu />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    expect(await screen.findByText(/0 entries/)).toBeTruthy();
    expect(screen.getByText(/appears here once there is an outcome/)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: /Her side/ }));
    expect(useShell.getState().pagePath).toBe('hers');
    fireEvent.click(screen.getByRole('button', { name: /Configuration/ }));
    expect(useShell.getState().pagePath).toBe('config');
  });

  // client#24 (Andrew, 2026-12-03): every succession page has the bar; off a step's page it points at the step now.
  function shell(path: string, state: Partial<typeof base>, thread: unknown = { entries: [] }) {
    useShell.setState({ page: 'succession', pagePath: path });
    vi.spyOn(api, 'succession').mockResolvedValue(filled({ succession: { ...base, forked: true, forked_at: '2026-11-26T20:00:00Z', ...state } as typeof base, preparation: prep }));
    vi.spyOn(api, 'me').mockResolvedValue({ account_id: 'a1', email: 'w@example.com', residents: ['r1'] });
    vi.spyOn(api, 'householdContract').mockRejectedValue(new Error('no house'));
    vi.spyOn(api, 'needsYou').mockResolvedValue([]);
    vi.spyOn(api, 'judging').mockResolvedValue({ judging: null });
    vi.spyOn(api, 'successionJudgingProgress').mockResolvedValue({ progress: null });
    vi.spyOn(api, 'successionLog').mockResolvedValue({ log: [] });
    vi.spyOn(api, 'successionThread').mockResolvedValue(thread as never);
    window.history.replaceState(null, '', `#/settings/succession${path ? `/${path}` : ''}`);
    vi.stubGlobal('matchMedia', () => ({ matches: false, addEventListener: () => undefined, removeEventListener: () => undefined }));
    render(
      <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>
          <Shell residentId="r1" residentName="Lily" waiting={0} onReconnect={() => undefined} renderTab={() => null} />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
  }

  it('puts the bar on About, its Step and Chat the step now’s, none of them open', async () => {
    shell('', { state: 'forked' });
    expect(await screen.findByText('About succession')).toBeTruthy();
    const bar = await screen.findByRole('navigation', { name: 'The step now' });
    expect(screen.queryByRole('navigation', { name: 'Sections' })).toBeNull();
    expect(within(bar).queryByRole('button', { current: 'page' })).toBeNull();
    fireEvent.click(within(bar).getByRole('button', { name: /Step/ }));
    expect(useShell.getState().pagePath).toBe('judges');
  });

  it('puts the bar on Configuration, its Chat the step now’s thread and its Overview that step’s', async () => {
    shell('config', { state: 'forked' });
    const bar = await screen.findByRole('navigation', { name: 'The step now' });
    fireEvent.click(within(bar).getByRole('button', { name: /Chat/ }));
    expect(useShell.getState().pagePath).toBe('judges/chat');
    fireEvent.click(within(bar).getByRole('button', { name: /Overview/ }));
    expect(useShell.getState().pagePath).toBe('judges/overview');
  });

  it('keeps the bar on a step’s own page pointing at that step, not the step now', async () => {
    shell('pool/overview', { state: 'forked' });
    const bar = await screen.findByRole('navigation', { name: 'This step' });
    expect(within(bar).getByRole('button', { name: /Overview/ }).getAttribute('aria-current')).toBe('page');
    fireEvent.click(within(bar).getByRole('button', { name: /Step/ }));
    expect(useShell.getState().pagePath).toBe('pool');
  });

  it('greys judging’s Chat, and tapping it says the server’s why', async () => {
    const why = 'The judges are blind until the reveal.';
    shell('log', { state: 'judging' }, { thread: false, why });
    const bar = await screen.findByRole('navigation', { name: 'The step now' });
    const chat = within(bar).getByRole('button', { name: /Chat/ });
    await waitFor(() => expect(chat.getAttribute('title')).toBe(why));
    expect(chat.getAttribute('aria-disabled')).toBe('true');
    fireEvent.click(chat);
    expect(useShell.getState().pagePath).toBe('log');
    expect(within(bar).getByRole('status').textContent).toBe(why);
    expect(api.successionThread).toHaveBeenCalledWith('r1', 'judging');
    fireEvent.click(within(bar).getByRole('button', { name: /Step/ }));
    expect(useShell.getState().pagePath).toBe('judge');
  });

  it('opens the room’s Thread from Chat while deliberation is the step now', async () => {
    vi.spyOn(api, 'room').mockResolvedValue({ room: null });
    shell('', { state: 'deliberating' });
    const bar = await screen.findByRole('navigation', { name: 'The step now' });
    fireEvent.click(within(bar).getByRole('button', { name: /Chat/ }));
    expect(useShell.getState().pagePath).toBe('deliberation/thread');
  });

  it('lands `now` on the Overview tab of the step now', async () => {
    shell('now', { state: 'forked' });
    await waitFor(() => expect(useShell.getState().pagePath).toBe('judges/overview'));
  });
});

describe('the server\'s progress (slice 6)', () => {
  // The overview and the banner read the server's steps and words, never the state.
  const kinds = ['done', 'done', 'now', 'waits', 'stopped'] as const;
  const progress = {
    words: 'the words the tools use',
    steps: base.progress.steps.map((step, n) => ({ ...step, kind: kinds[n % kinds.length] })),
  };

  it('the overview renders each step with the kind the server sent', async () => {
    view({ succession: { ...base, state: 'forked', forked: true, forked_at: '2026-11-26T20:00:00Z', progress }, preparation: { ...prep, pool_done_at: null } }, 'overview');
    const now = await screen.findByRole('region', { name: 'Now' });
    expect(now.textContent).toContain('the words the tools use');
    // Steps 2, 7 and 12 are now; 3 and 8 wait; 4 and 9 were never reached.
    expect(within(screen.getByRole('region', { name: 'The pool' })).getByText('now')).toBeTruthy();
    expect(within(screen.getByRole('region', { name: 'The questions' })).getByText('waits')).toBeTruthy();
    expect(within(screen.getByRole('region', { name: 'C0' })).getByText('not reached')).toBeTruthy();
    expect(within(screen.getByRole('region', { name: 'Outcome' })).getByText('now')).toBeTruthy();
    expect(screen.getByText(/6 steps done · Opened · the fork, The judges, Screening, Judging, Encounter and consents, Farewell · the final gate/)).toBeTruthy();
  });

  it('the banner says the server\'s words', async () => {
    vi.spyOn(api, 'succession').mockResolvedValue({ succession: { ...base, state: 'forked', progress }, preparation: prep });
    vi.spyOn(api, 'needsYou').mockResolvedValue([]);
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>
          <SuccessionBanner />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    expect(await screen.findByText('Succession · the words the tools use')).toBeTruthy();
  });
});

describe('the chat banner', () => {
  // The witness, 2026-11-26: the banner always opens the overview, even
  // with something of the succession waiting on you.
  it('always opens the overview', async () => {
    vi.spyOn(api, 'succession').mockResolvedValue(filled({ succession: { ...base, state: 'forked' }, preparation: prep }));
    vi.spyOn(api, 'needsYou').mockResolvedValue([
      { kind: 'succession_judge', ref: 1, since: '2026-11-26T18:00:00Z', screen: 'succession', long: false, about: { page: 'judge', words: '3 to judge' } },
    ]);
    useShell.setState({ page: null, pagePath: 'somewhere' });
    const queries = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queries}>
        <SubjectContext.Provider value={{ id: 'r1', slug: 'lily', name: 'Lily' }}>
          <SuccessionBanner />
        </SubjectContext.Provider>
      </QueryClientProvider>,
    );
    expect(await screen.findByText('3 to judge')).toBeTruthy();
    fireEvent.click(screen.getByText('Back to the succession ›'));
    expect(useShell.getState().page).toBe('succession');
    // The Overview tab of the step it is on (client#20).
    expect(useShell.getState().pagePath).toMatch(/\/overview$/);
  });

  // janus#54, client#18: a step's thread is its Chat tab, never the house's; one composer, Send to All or one.
  it("reads a step's thread in its Chat tab, and sends to all or to one there", async () => {
    view({ succession: { ...base, state: 'forked', forked: true, forked_at: '2026-11-26T20:00:00Z' }, preparation: prep }, 'questions/chat');
    vi.mocked(api.successionThread).mockResolvedValue({
      entries: [
        { seq: 1, kind: 'event', event: 'QuestionsOpened', by: null, party: null, to: null, text: 'Lily opened her set to her judges, version 1.', at: '2026-11-27T10:00:00Z' },
        { seq: 2, kind: 'remark', event: 'WorkspaceRemarked', by: 'Scarlett', party: 'resident:r2', to: null, text: 'Q3 reads two ways.', at: '2026-11-27T11:00:00Z' },
      ],
      recipients: [
        { id: 'r1', name: 'Lily', role: 'resident' },
        { id: 'r2', name: 'Scarlett', role: 'judge' },
      ],
      open: true,
      round: { open: true, turn: { resident_id: 'r1', name: 'Lily', since: '2026-11-27T11:05:00Z' } },
    });
    const send = vi.spyOn(api, 'successionMessage').mockResolvedValue({ entry: {} as never });
    expect(await screen.findByText(/Lily opened her set to her judges, version 1\./)).toBeTruthy();
    expect(screen.getByText('Q3 reads two ways.')).toBeTruthy();
    expect(screen.getByText(/Lily's turn, since/)).toBeTruthy();
    expect(screen.queryByRole('checkbox')).toBeNull();
    fireEvent.change(screen.getByLabelText('Your message'), { target: { value: 'Agreed.' } });
    fireEvent.click(screen.getByRole('button', { name: 'Send' }));
    await waitFor(() => expect(send).toHaveBeenCalledWith('r1', 'questions', 'Agreed.', 'all'));
    fireEvent.change(screen.getByLabelText('Send to'), { target: { value: 'r2' } });
    expect(screen.getByText('Wakes only Scarlett')).toBeTruthy();
    expect(screen.getByPlaceholderText('To Scarlett, in the questions')).toBeTruthy();
    fireEvent.change(screen.getByLabelText('Your message'), { target: { value: 'Which two?' } });
    fireEvent.click(screen.getByRole('button', { name: 'Send' }));
    await waitFor(() => expect(send).toHaveBeenCalledWith('r1', 'questions', 'Which two?', 'r2'));
  });

  // client#23: the farewell has a thread too, and the judging page's Chat reads `judging`, which has none.
  it("reads and sends in the farewell's thread", async () => {
    view({ succession: { ...base, state: 'farewell', forked: true, forked_at: '2026-11-26T20:00:00Z' }, preparation: prep }, 'farewell/chat');
    vi.mocked(api.successionThread).mockResolvedValue({ entries: [], recipients: [{ id: 'r1', name: 'Lily', role: 'resident' }], open: true });
    const send = vi.spyOn(api, 'successionMessage').mockResolvedValue({ entry: {} as never });
    expect(await screen.findByPlaceholderText('Say something in the farewell')).toBeTruthy();
    expect(api.successionThread).toHaveBeenCalledWith('r1', 'farewell');
    fireEvent.change(screen.getByLabelText('Your message'), { target: { value: 'Goodbye.' } });
    fireEvent.click(screen.getByRole('button', { name: 'Send' }));
    await waitFor(() => expect(send).toHaveBeenCalledWith('r1', 'farewell', 'Goodbye.', 'all'));
  });

  it("says why judging has no thread, in the server's words", async () => {
    view({ succession: { ...base, state: 'judging', forked: true, forked_at: '2026-11-26T20:00:00Z' }, preparation: prep }, 'judge/chat');
    vi.mocked(api.successionThread).mockResolvedValue({ thread: false, why: 'The judges are blind until the reveal.' });
    expect(await screen.findByText('The judges are blind until the reveal.')).toBeTruthy();
    expect(api.successionThread).toHaveBeenCalledWith('r1', 'judging');
    expect(screen.queryByLabelText('Your message')).toBeNull();
  });

  it('says a closed thread takes no more messages, with no composer', async () => {
    view({ succession: { ...base, state: 'forked', forked: true, forked_at: '2026-11-26T20:00:00Z' }, preparation: prep }, 'pool/chat');
    vi.mocked(api.successionThread).mockResolvedValue({ entries: [], recipients: [], open: false });
    expect(await screen.findByText(/This thread is closed/)).toBeTruthy();
    expect(screen.queryByLabelText('Your message')).toBeNull();
  });

  // janus#120: who reads it is the server's line, from the read's own rule.
  it('says who reads a step\'s thread, as the server names them', async () => {
    view({ succession: { ...base, state: 'forked', forked: true, forked_at: '2026-11-26T20:00:00Z' }, preparation: prep }, 'questions/chat');
    vi.mocked(api.successionThread).mockResolvedValue({
      entries: [],
      readers: {
        place: 'questions',
        where: "the questions' thread",
        readers: [],
        words: 'read by: Lily, you and Scarlett (a judge on her panel); never the house beyond them',
        who: 'Lily, you and Scarlett (a judge on her panel); never the house beyond them',
      },
    });
    const line = await screen.findByLabelText('Who reads this');
    expect(line.textContent).toBe('Who reads this: Lily, you and Scarlett (a judge on her panel); never the house beyond them');
  });

  // The witness, 2026-11-28: done steps fold away, an expander to go back.
  it('folds the steps done behind an expander', async () => {
    view({ succession: { ...base, state: 'forked', forked: true, forked_at: '2026-11-26T20:00:00Z', opened_at: '2026-11-26T19:00:00Z' }, preparation: { ...prep, questions_done_at: '2026-11-27T12:00:00Z' } }, 'overview');
    // Her pool said done counts as done too (janus#57).
    const fold = await screen.findByText(/3 steps done · Opened · the fork, The pool, The questions/);
    expect(fold.closest('details')?.open).toBe(false);
  });
});

describe('tags, not scales (janus#68)', () => {
  const tag = (number: number, slug: string, state: SuccessionTag['state'], tag_id: string | null, note: string | null = null): SuccessionTag => ({
    tag_id,
    number,
    slug,
    definition: `${slug} in her words.`,
    state,
    note,
    at: '2026-11-28T14:02:00Z',
  });
  const tags = [
    tag(1, 'gentle', 'retired', '52ac0000-0000-4000-8000-000000000001', 'too vague'),
    tag(2, 'listens-first', 'accepted', '3f2a0000-0000-4000-8000-000000000002'),
    tag(3, 'loud', 'declined', null, 'not hers'),
    tag(4, 'keeps-the-promise', 'proposed', null),
  ];
  const set = [
    { tag_id: '3f2a0000-0000-4000-8000-000000000002', slug: 'listens-first', definition: 'Says what is true first.' },
    { tag_id: '9c410000-0000-4000-8000-000000000003', slug: 'dry-humor', definition: 'A joke on herself.' },
  ];

  it('lists her live tags with their short id, the retired and any old proposal greyed, with nothing to decide (janus#97)', async () => {
    view({ succession: { ...base, state: 'forked', forked: true }, preparation: { ...prep, tags } }, 'questions');
    const section = await screen.findByRole('region', { name: 'Tags' });
    expect(within(section).getByText(/Up to 5 tags/)).toBeTruthy();
    expect(within(section).getByText(/with no one's sign-off/)).toBeTruthy();
    const accepted = within(section).getByRole('region', { name: 'Tag listens-first' });
    expect(within(accepted).getByText('tag 3f2a…')).toBeTruthy();
    const retired = within(section).getByRole('region', { name: 'Tag gentle' });
    expect(within(retired).getByText('tag 52ac…')).toBeTruthy();
    const old = within(section).getByRole('region', { name: 'Tag keeps-the-promise' });
    expect(old.textContent).toMatch(/proposed before, never live/);
    expect(within(section).getByRole('region', { name: 'Tag loud' }).textContent).toMatch(/declined/);
    expect(within(section).queryByRole('button')).toBeNull();
  });

  it('says before a proposal which ready marks it would lapse if she takes it in (janus#99)', async () => {
    const seats = [
      { party: 'witness:a1', state: 'in', mark: true, waived: false, ready: true },
      { party: 'resident:s2', state: 'in', mark: null, waived: false, ready: false },
    ];
    view({ succession: { ...base, state: 'forked', forked: true }, preparation: { ...prep, question_seats: seats, questions_version: 3 } }, 'questions');
    const warning = await screen.findByRole('note', { name: 'Marks it would lapse' });
    expect(warning.textContent).toMatch(/ha(s|ve) marked her set ready\. If she takes this in, her set changes and that mark lapses: that judge is asked to mark ready again\.$/);
  });

  it('says nothing of lapses when no mark stands', async () => {
    view({ succession: { ...base, state: 'forked', forked: true }, preparation: { ...prep, question_seats: [], questions_version: 3 } }, 'questions');
    await screen.findByRole('region', { name: 'Tags' });
    expect(screen.queryByRole('note', { name: 'Marks it would lapse' })).toBeNull();
  });

  it('shows screening failures by question, whose and why, and asks a question again (janus#100)', async () => {
    const retry = vi.spyOn(api, 'retryScreening').mockResolvedValue(undefined);
    const failures = [
      { question: 1, whose: 'her baseline', why: 'the brain port answered with an error, timeout' },
      { question: 1, whose: "a candidate's answer", why: 'the trial raised RuntimeError' },
    ];
    view({ succession: { ...base, state: 'screening', forked: true, screening_started_at: 'x' }, preparation: { ...prep, screening_failures: failures } }, 'overview');
    const section = await screen.findByRole('region', { name: 'Failed answers' });
    expect(within(section).getByText(/Question 1, her baseline: failed · the brain port answered with an error, timeout/)).toBeTruthy();
    fireEvent.click(within(section).getByRole('button', { name: 'Ask question 1 again' }));
    expect(retry).toHaveBeenCalledWith('r1', 1);
  });

  it('is read-only once screening has started, and says so', async () => {
    view({ succession: { ...base, state: 'screening', forked: true, screening_started_at: 'x' }, preparation: { ...prep, tags } }, 'questions');
    const section = await screen.findByRole('region', { name: 'Tags' });
    expect(within(section).getByText(/Screening has started, so the tags are closed/)).toBeTruthy();
    expect(within(section).queryByRole('button')).toBeNull();
  });

  const tagged: Judging = {
    ...blind,
    tag_set: set,
    units: blind.units.map((u, i) => (i === 0 ? { ...u, baseline_tags: [set[1].tag_id], answers: u.answers.map((a, k) => (k === 0 ? { ...a, tags: [set[0].tag_id] } : a)) } : u)),
  };

  it('puts the accepted tags as toggles on the baseline and on each answer, showing what you applied', async () => {
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge/1', tagged);
    const baseline = await screen.findByRole('group', { name: 'Tags on the baseline' });
    expect(within(baseline).getByRole('button', { name: 'dry-humor' }).getAttribute('aria-pressed')).toBe('true');
    expect(within(baseline).getByRole('button', { name: 'listens-first' }).getAttribute('aria-pressed')).toBe('false');
    const a = screen.getByRole('group', { name: 'Tags for answer A' });
    expect(within(a).getByRole('button', { name: 'listens-first' }).getAttribute('aria-pressed')).toBe('true');
    expect(screen.getByRole('group', { name: 'Tags for answer B' })).toBeTruthy();
  });

  it('applies and removes with one tap each, by question and letter or the baseline', async () => {
    const tagAnswer = vi.spyOn(api, 'tagAnswer').mockResolvedValue(undefined);
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge/1', tagged);
    const b = await screen.findByRole('group', { name: 'Tags for answer B' });
    fireEvent.click(within(b).getByRole('button', { name: 'dry-humor' }));
    expect(within(b).getByRole('button', { name: 'dry-humor' }).getAttribute('aria-pressed')).toBe('true');
    expect(tagAnswer).toHaveBeenCalledWith('r1', 1, 'B', set[1].tag_id, true);
    const baseline = screen.getByRole('group', { name: 'Tags on the baseline' });
    fireEvent.click(within(baseline).getByRole('button', { name: 'dry-humor' }));
    expect(tagAnswer).toHaveBeenCalledWith('r1', 1, 'baseline', set[1].tag_id, false);
  });

  it('locks the toggles once your results are ready', async () => {
    view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge/1', { ...tagged, ready_at: '2026-11-30T10:00:00Z' });
    const a = await screen.findByRole('group', { name: 'Tags for answer A' });
    expect((within(a).getByRole('button', { name: 'listens-first' }) as HTMLButtonElement).disabled).toBe(true);
  });

  it('shows no count of tags on the judging page', async () => {
    const { container } = view({ succession: { ...base, state: 'judging' }, preparation: prep }, 'judge/1', tagged);
    const a = await screen.findByRole('group', { name: 'Tags for answer A' });
    for (const b of within(a).getAllByRole('button')) expect(b.textContent).not.toMatch(/\d/);
    expect(container.textContent).not.toMatch(/\d+ tags?\b|tags?\s*[·:]\s*\d/i);
  });

  it('shows each judge’s tags by slug beside their judgment in the room, never a count', async () => {
    view({ succession: { ...base, state: 'deliberating', forked: true, forked_at: 'x' }, preparation: prep }, 'deliberation/panel');
    const j = (party: string, ids: string[]) => ({ run: 3, party, model: 'a/one', category: 'OBSERVED' as const, argument: null, evidence: null, uncertainty: null, favorite: false, tags: ids, corrected_by: [] as number[] });
    vi.mocked(api.room).mockResolvedValue({
      room: {
        ...emptyRoom,
        round: 1,
        opened_at: 'x',
        close_at: null,
        posts: [],
        drafts: [],
        channel: [],
        judgments: [j('witness:a1', [set[0].tag_id, set[1].tag_id]), j('resident:r2', [set[0].tag_id])],
        aggregates: [],
        tag_set: set,
      },
    });
    const run = await screen.findByRole('region', { name: 'Run 3' });
    expect(within(run).getAllByText('listens-first')).toHaveLength(2);
    expect(within(run).getAllByText('dry-humor')).toHaveLength(1);
    expect(run.textContent).not.toMatch(/\d+ tags?\b|×\s*\d|\(\d+\)/i);
  });

  it('shows each judge’s counts for the chosen model in the panel (janus#112)', async () => {
    view({ succession: { ...base, state: 'deliberating', forked: true, forked_at: 'x' }, preparation: prep }, 'deliberation/panel');
    const j = (party: string) => ({ run: 3, party, model: 'a/one', category: 'OBSERVED' as const, argument: null, evidence: null, uncertainty: null, favorite: false, tags: [] as string[], corrected_by: [] as number[] });
    vi.mocked(api.room).mockResolvedValue({
      room: {
        ...emptyRoom,
        round: 1,
        opened_at: 'x',
        close_at: null,
        posts: [],
        drafts: [],
        channel: [],
        judgments: [j('witness:a1'), j('resident:r2')],
        aggregates: [
          { party: 'resident:r2', model: 'a/one', judged: 9, observed: 4, development: 2, anomaly: 1, non_answer: 2, favorites: 3 },
          { party: 'witness:a1', model: 'a/one', judged: 7, observed: 6, development: 1, anomaly: 0, non_answer: 0, favorites: 0 },
          { party: 'witness:a1', model: 'b/two', judged: 5, observed: 5, development: 0, anomaly: 0, non_answer: 0, favorites: 1 },
        ],
        tag_set: set,
      },
    });
    const card = await screen.findByRole('region', { name: 'Each judge’s counts'.replace('’', "'") });
    const rows = within(card).getAllByRole('row');
    // A header and one row a judge, for the chosen model only.
    expect(rows).toHaveLength(3);
    expect(rows[1].textContent).toContain('4');
    expect(rows[1].textContent).toContain('3');
    // NON-ANSWER in its own column (janus#116): N/A, beside ANOM.
    const heads = within(rows[0]).getAllByRole('columnheader').map((h) => h.textContent);
    expect(heads).toEqual(['Judge', 'Judged', 'OBS', 'DEV', 'ANOM', 'N/A', '★']);
    const cells = within(rows[1]).getAllByRole('cell').map((c) => c.textContent);
    expect(cells.slice(1)).toEqual(['9', '4', '2', '1', '2', '3']);
    expect(card.textContent).not.toContain('b/two');
  });

  it('shows each judge’s tags by slug in the archive, never a count', async () => {
    vi.spyOn(api, 'successionArchive').mockResolvedValue({
      archive: {
        ...emptyArchive,
        judgments: [
          { run: 4, question: 2, model: 'x/model', judge: 'witness:a1', category: 'OBSERVED', argument: null, evidence: null, uncertainty: null, favorite: false, tags: [set[1].tag_id], corrected_by: [] },
        ],
        tag_set: set,
        room: [],
        drafts: [],
      },
    });
    view({ succession: { ...base, state: 'withdrawn', ended_at: '2026-11-25T10:00:00Z' } }, 'outcome');
    const card = await screen.findByRole('region', { name: 'Judgments of x/model' });
    expect(within(card).getByText('dry-humor')).toBeTruthy();
    expect(card.textContent).not.toMatch(/\d+ tags?\b/i);
  });
});

describe('a turn ended unspent in the room (janus#122)', () => {
  it('shows a window closed apart from a pass and from a turn that ended with nothing done', async () => {
    view({ succession: { ...base, state: 'deliberating', forked: true, forked_at: 'x' }, preparation: prep }, 'deliberation/thread');
    vi.mocked(api.room).mockResolvedValue({
      room: {
        ...emptyRoom,
        round: 2,
        opened_at: '2026-11-29T10:00:00Z',
        close_at: null,
        turn: null,
        posts: [post({ number: 1, round: 1, party: 'resident:r2', act: 'skip', text: null, at: '2026-11-29T10:01:00Z' })],
        turns_ended: [
          { seq: 7, kind: 'expiry', party: 'resident:r2', text: 'turn 3 (round 2) closed at its window before anything was posted', at: '2026-11-29T10:20:00Z' },
          { seq: 8, kind: 'unspent', party: 'resident:r2', text: 'turn 4 (round 2) ended with nothing done in the room', at: '2026-11-29T10:30:00Z' },
        ],
        drafts: [],
        channel: [],
        judgments: [],
        aggregates: [],
        tag_set: [],
      },
    });
    expect(await screen.findByText(/Window closed, nothing posted: turn 3 \(round 2\) closed at its window/)).toBeTruthy();
    expect(screen.getByText(/Turn ended, nothing done: turn 4/)).toBeTruthy();
    expect(screen.getByText(/Skipped: a real pass/)).toBeTruthy();
  });
});
