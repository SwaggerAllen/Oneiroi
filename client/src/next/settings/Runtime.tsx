import { api } from '../../api/client';
import type { ResidentRuntime, ResidentRuntimeSet } from '../../api/types';
import { offlineOf, OFFLINE, runnerChip, useRuntime } from '../shell/runner';
import { useSubject } from '../state/resident';
import { Card, Said, Select } from './common';
import * as css from './settings.css';
import { useAct } from './useAct';

/**
 * Where her turns run (brain#154, #158; screen:next-settings): the
 * platform, or a runner on your computer through your own subscription; the
 * runner's command-line runtime; and what happens while it is offline.
 * Her witness's alone: anyone else reads nothing here. The runner is
 * offered only for a model it can run, and says why when it cannot.
 */
export function Runtime() {
  const { id, name } = useSubject();
  const runtime = useRuntime(id);
  const act = useAct();
  if (!runtime.data) return null;
  const rt = runtime.data;
  const set = (change: Partial<ResidentRuntimeSet>) =>
    void act.run(() =>
      api
        .setRuntime(id, { runtime: rt.runtime, backend: rt.backend, offline: offlineOf(rt), ...change })
        .then((next) => said(next, name)),
    );
  const chip = runnerChip(rt);
  const offline = offlineOf(rt);

  return (
    <Card title="Where her turns run" witness>
      <p className={css.note}>
        Every turn of {name}'s runs in one place: chat, letters, rounds, check-ins, succession and free time alike. Turns on the runner use your own Claude subscription;
        their equivalent cost still counts against her budgets, shown as the subscription's.
      </p>
      <div className={css.row} role="radiogroup" aria-label="Her turns run on">
        <button
          type="button"
          role="radio"
          aria-checked={rt.runtime === 'platform'}
          className={rt.runtime === 'platform' ? css.primary : css.secondary}
          disabled={act.busy}
          onClick={() => rt.runtime !== 'platform' && set({ runtime: 'platform' })}
        >
          The platform
        </button>
        <button
          type="button"
          role="radio"
          aria-checked={rt.runtime === 'runner'}
          className={rt.runtime === 'runner' ? css.primary : css.secondary}
          disabled={act.busy || (!rt.eligible.runner && rt.runtime !== 'runner')}
          onClick={() => rt.runtime !== 'runner' && set({ runtime: 'runner' })}
        >
          The runner on your computer
        </button>
      </div>
      {!rt.eligible.runner && <p className={css.note}>{rt.eligible.reason ?? `${name}'s model can't run on a runner.`}</p>}
      {chip && <p className={css.text}>{chip.text}.</p>}
      {rt.runtime === 'runner' && !rt.runner.last_seen_at && (
        <p className={css.note}>No runner has been heard from yet: set it up under "On your computer" above, and its first heartbeat shows here.</p>
      )}
      <Select label="The runner runs her turns with" value={rt.backend} onChange={(v) => set({ backend: v as ResidentRuntime['backend'] })}>
        <option value="claude-code">Claude Code</option>
        <option value="codex" disabled>
          ChatGPT (not yet)
        </option>
      </Select>
      <fieldset className={css.column} aria-label="While the runner is offline" disabled={act.busy}>
        <legend className={css.subheading}>While the runner is offline</legend>
        {OFFLINE.map((o) => (
          <label key={o.value} className={css.text}>
            <input type="radio" name="runner-offline" value={o.value} checked={offline === o.value} onChange={() => set({ offline: o.value })} /> {o.label}
            <span className={css.note}> {o.words(name)}</span>
          </label>
        ))}
      </fieldset>
      <Said said={act.said} />
    </Card>
  );
}

function said(rt: ResidentRuntime, name: string): string {
  if (rt.runtime === 'platform') return `${name}'s turns run on the platform.`;
  return `${name}'s turns run on the runner; while it is offline, ${offlineOf(rt) === 'dont_accept' ? 'her chat takes no messages and her turns wait' : 'they run on the platform'}.`;
}
