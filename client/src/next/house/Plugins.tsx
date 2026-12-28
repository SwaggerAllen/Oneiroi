import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import type { ActivityPluginListed, QueueOverview } from '../../api/types';
import { Card, Field, Said, Select } from '../settings/common';
import * as css from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { useQueueSpace } from './queueSpace';

const STATE_WORDS: Record<ActivityPluginListed['state'], string> = { enabled: 'enabled', available: 'available', conditional: 'conditional' };

/**
 * The household's activity plugins (sunna/queue#34), in Setting up: each
 * enabled, available or conditional with what it still needs, and for a
 * witness Enable and Disable, a refusal said as the server words it.
 * Enabling changes nothing else: no task, template, schedule or file.
 */
export function ActivityPlugins({ overview: q }: { overview: QueueOverview }) {
  const { key: QUEUE, space } = useQueueSpace();
  const plugins = useQuery({ queryKey: [...QUEUE, 'plugins'], queryFn: api.activityPlugins, enabled: space.kind === 'house' });
  if (space.kind !== 'house') return null;
  const witness = q.me.startsWith('witness:');
  return (
    <Card title="Activity plugins" label="Activity plugins">
      <p className={css.note}>What the queue does for each kind of activity. Enabling one makes its activities available to templates and tasks, and changes nothing else.</p>
      {plugins.isPending && <p className={css.note}>Reading…</p>}
      {plugins.isError && <p className={css.refused}>The activity plugins could not be read.</p>}
      {plugins.data?.plugins.map((p) => <Plugin key={p.key} p={p} overview={q} witness={witness} />)}
    </Card>
  );
}

function Plugin({ p, overview: q, witness }: { p: ActivityPluginListed; overview: QueueOverview; witness: boolean }) {
  const { key: QUEUE } = useQueueSpace();
  const act = useAct();
  const [note, setNote] = useState('');
  const [asks, setAsks] = useState<Record<string, string>>({});
  const unmet = p.needs.filter((n) => !n.met);
  const residents = q.members.filter((m) => m.kind === 'resident');
  const enable = () =>
    void act.run(
      () => api.enableActivityPlugin(p.key, note.trim(), p.asks.length > 0 ? asks : undefined).then(() => (setNote(''), `${p.title} is enabled.`)),
      QUEUE,
    );
  const disable = () => void act.run(() => api.disableActivityPlugin(p.key, note.trim()).then(() => (setNote(''), `${p.title} is disabled.`)), QUEUE);
  return (
    <section className={css.column} aria-label={`Plugin ${p.key}`}>
      <span className={css.subheading}>
        {p.title}
        <span className={css.meta}>
          {' '}
          · {p.key} v{p.version} · {STATE_WORDS[p.state]}
          {p.builtin ? ', built in' : ''}
        </span>
      </span>
      {p.about && <span className={css.note}>{p.about}</span>}
      <span className={css.meta}>{p.activities.map((a) => `${a.key}${a.gated ? ' (gated)' : ''}`).join(', ')}</span>
      {unmet.length > 0 && (
        <ul className={css.list} aria-label={`What ${p.key} still needs`}>
          {unmet.map((n) => (
            <li key={n.key} className={css.warn}>
              Still needs: {n.words}
            </li>
          ))}
        </ul>
      )}
      {p.enabled && p.state === 'enabled' && !p.builtin && <span className={css.meta}>enabled by {p.enabled.by}{p.enabled.note ? `: ${p.enabled.note}` : ''}</span>}
      {witness && !p.builtin && (
        <div className={css.column}>
          {p.state !== 'enabled' &&
            p.asks.map((a) => (
              <Select key={a.key} label={a.label} value={asks[a.key] ?? ''} onChange={(v) => setAsks({ ...asks, [a.key]: v })}>
                <option value="">Choose…</option>
                {residents.map((r) => (
                  <option key={r.assignee} value={r.assignee}>
                    {r.name}
                  </option>
                ))}
              </Select>
            ))}
          <Field label="Note" value={note} onChange={(e) => setNote(e.target.value)} />
          <div className={css.row}>
            {/* Enable is offered while conditional too: its refusal names the one requirement missing (sunna/queue#34). */}
            {p.state !== 'enabled' && (
              <button type="button" className={css.primary} disabled={act.busy || !note.trim() || p.asks.some((a) => !asks[a.key])} onClick={enable}>
                Enable
              </button>
            )}
            {p.state === 'enabled' && (
              <button type="button" className={css.secondary} disabled={act.busy || !note.trim()} onClick={disable}>
                Disable
              </button>
            )}
          </div>
        </div>
      )}
      <Said said={act.said} />
    </section>
  );
}
