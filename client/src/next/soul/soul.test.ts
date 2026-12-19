import { describe, expect, it } from 'vitest';
import type { Switch } from '../../api/client';
import type { PluginEntry, Tag } from '../../api/types';
import { draftSwitches, mayMoveAlone, pluginActions, proposedTags, soulPage, switchChanges, tallyLine } from './soul';

const plugin = (p: Partial<PluginEntry>): PluginEntry => ({
  key: 'k',
  name: 'K',
  about: '',
  tier: 'first_party',
  place: 'prefix',
  reads: [],
  installed: true,
  on: true,
  carried_over: false,
  changed_by: null,
  changed_at: null,
  ...p,
});

describe('soul', () => {
  it('drafts the first platform term on without making it movable alone', () => {
    const term = { key: 'platform_reads_tool_use', default: true, safe: true, value: false } as Switch;
    expect(draftSwitches([term], true)[term.key]).toBe(true);
    expect(draftSwitches([term], false)[term.key]).toBe(false);
    expect(mayMoveAlone(term)).toBe(false);
    expect(mayMoveAlone({ ...term, value: true })).toBe(false);
    expect(mayMoveAlone({ ...term, key: 'witness_reads_tool_use', safe: false, value: true })).toBe(true);
  });
  it('reads the stack top as a page', () => {
    expect(soulPage('')).toEqual({ page: 'root' });
    expect(soulPage('habits')).toEqual({ page: 'habits' });
    expect(soulPage('edit/SOUL.md')).toEqual({ page: 'edit', file: 'SOUL.md' });
    // Only the identity files are proposed from here; anything else is the root.
    expect(soulPage('edit/AGENTS.md')).toEqual({ page: 'root' });
    expect(soulPage('nowhere')).toEqual({ page: 'root' });
    expect(soulPage('memory')).toEqual({ page: 'memory' });
    expect(soulPage('memory/12')).toEqual({ page: 'bookmark', number: 12 });
    expect(soulPage('memory/x')).toEqual({ page: 'root' });
  });

  it('names the switches a drafted version moves', () => {
    const s = (key: string, value: boolean) => ({ key, value }) as Switch;
    expect(switchChanges([s('a', true), s('b', false)], { a: false, b: false }).map((x) => x.key)).toEqual(['a']);
  });

  it('keeps her open tag proposals, not the set or yours', () => {
    const tags: Tag[] = [
      { slug: 'a', state: 'proposed', note: null, proposed_by: { kind: 'resident', id: 'r' }, created_at: '2026-11-01T00:00:00Z', decided_at: null },
      { slug: 'b', state: 'active', note: null, proposed_by: null, created_at: '2026-11-01T00:00:00Z', decided_at: null },
      { slug: 'c', state: 'proposed', note: null, proposed_by: { kind: 'witness', id: 'w' }, created_at: '2026-11-01T00:00:00Z', decided_at: null },
    ];
    expect(proposedTags(tags).map((t) => t.slug)).toEqual(['a']);
  });

  it('tallies predictions with zeros', () => {
    expect(tallyLine({ right: 2 })).toBe('2 right · 0 wrong · 0 void');
  });

  it('offers what the plugin rules allow (brain#68)', () => {
    const labels = (p: PluginEntry, open = false) => pluginActions(p, open).map((a) => a.label);
    expect(labels(plugin({ installed: false, on: false }))).toEqual(['Propose install']);
    expect(labels(plugin({ on: false }))).toEqual(['Propose on', 'Propose removal']);
    expect(labels(plugin({ tier: 'installable' }))).toEqual(['Switch off', 'Propose removal']);
    expect(labels(plugin({}))).toEqual(['Propose off', 'Propose removal']);
    expect(labels(plugin({}), true)).toEqual([]);
  });
});
