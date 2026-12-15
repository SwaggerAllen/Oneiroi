import { cleanup, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it } from 'vitest';
import { CODER_KINDS, CODER_WORDS, CoderNoticeItem, coderSentence, isCoderKind, type CoderEntry } from './CoderNotice';

afterEach(cleanup);

const entry = (kind: CoderEntry['kind'], about: Record<string, unknown>): CoderEntry => ({ kind, ref: `${kind}-1`, since: '2026-12-13T09:00:00Z', screen: 'queue', about });

// Her coder's six bell kinds (contract §8; sunna#217 to #219), in words.
describe("her coder's bell entries", () => {
  it('has a label for each of the queue’s six kinds, and knows them from the rest', () => {
    expect(Object.keys(CODER_WORDS).sort()).toEqual([...CODER_KINDS].sort());
    expect(isCoderKind('binding_ended')).toBe(true);
    expect(isCoderKind('coder_permission')).toBe(false);
  });

  it('says what a limit blocked, its reset, and each step it refused with why', () => {
    const line = coderSentence(entry('coder_limit', { runtime: 'claude-code', turn_ref: 't-9', reset: '2026-12-13T20:00:00Z', blocked: ['123.8', '123.9'], refused: [{ step: '123.10', reason: 'already done' }] }));
    expect(line).toMatch(/^Claude Code usage limit: blocked 123\.8, 123\.9; resets .+\. Not blocked: 123\.10 \(already done\)$/);
    expect(coderSentence(entry('coder_limit', { runtime: 'codex', reset: null, blocked: [], refused: [] }))).toBe('Codex usage limit: blocked no step; no reset given');
  });

  it('names the primary doing a limited secondary’s step only when it is known', () => {
    expect(coderSentence(entry('secondary_limited', { runtime: 'codex', step: '123.8', reset: null }))).toBe('Codex limit reached; her primary coder is doing 123.8 itself; no reset given');
    expect(coderSentence(entry('secondary_limited', { runtime: 'codex', step: '123.8', reset: null, primary: 'claude-code' }))).toBe('Codex limit reached; Claude Code is doing 123.8 itself; no reset given');
  });

  it('says a secondary is usable again, a reset passed, a conversation ended and a delegation orphaned', () => {
    expect(coderSentence(entry('secondary_reset', { runtime: 'codex' }))).toBe('Codex is usable again');
    expect(coderSentence(entry('limit_reset_due', { step: '123.8', runtime: 'claude-code', reset: '2026-12-13T08:00:00Z' }))).toBe(
      "123.8: Claude Code's reset time has passed; the step stays blocked until reopened",
    );
    expect(coderSentence(entry('binding_ended', { step: '123.8', title: 'On rivers' }))).toBe('123.8: its bound conversation On rivers ended');
    expect(coderSentence(entry('binding_ended', { step: '123.8', title: null }))).toBe('123.8: its bound conversation ended');
    expect(coderSentence(entry('delegation_orphaned', { step: '123.8', delegation_id: 'd-1', outcome: 'failed' }))).toBe("123.8: delegation d-1 ended failed after its step's binding was cleared");
    expect(coderSentence(entry('work_check_disagreed', { step: '163.5', rest: 'running, holding: nothing of yours is ready in what is open' }))).toBe(
      'Her line passed over 163.5, a step the house shows as waiting on her; it rested: running, holding: nothing of yours is ready in what is open',
    );
  });

  it('renders an entry as a link when the bell gives one, and as an item otherwise', () => {
    const { rerender } = render(<CoderNoticeItem entry={entry('secondary_reset', { runtime: 'codex' })} href="#/settings/connections" />);
    const link = screen.getByRole('link', { name: CODER_WORDS.secondary_reset });
    expect(link.getAttribute('href')).toBe('#/settings/connections');
    expect(link.textContent).toContain('Codex is usable again');
    rerender(<CoderNoticeItem entry={entry('binding_ended', { step: '1.2', title: 'On rivers' })} />);
    expect(screen.getByRole('group', { name: CODER_WORDS.binding_ended }).textContent).toMatch(/^Her coder · conversation ended1\.2: its bound conversation On rivers endedsince /);
  });
});
