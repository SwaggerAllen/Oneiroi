import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import type { QueueOverview, QueueSpec, ScheduleBody, TemplateSchedule } from '../../api/types';
import { useAction } from '../state/useAction';
import { isTime } from '../time/rules';
import * as css from '../time/time.css';
import { HOUSE } from './keys';
import { holderChoices, ROLE_WORDS } from './queueText';
import { drawsPass, ENDS_LINE, fieldId, openRoles, OVERVIEW, SCHEDULES, settingFields, settingsBody, settingValues, type FieldValue } from './scheduleText';

const keyOf = (label: string) =>
  label
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 40);

const clockWords = (s: TemplateSchedule) => (s.clock.kind === 'resident' ? `${s.clock.name ?? 'her'}'s clock, ${s.clock.zone}` : `the house's clock, ${s.clock.zone}`);

function holdWords(h: TemplateSchedule['holds']): string {
  const on = [h.quiet_hours ? 'quiet hours' : null, h.digest ? 'her digest' : null].filter(Boolean);
  return on.length ? `held for ${on.join(' and ')}` : 'no holds';
}

/**
 * Schedules that name a template (sunna/checkins#3, #6; screen:next-time):
 * a witness reads and sets each, its key, label, time, clock, template and
 * project, the holders of the roles the template leaves open, its steps'
 * settings and its two holds, and never a plugin (A56). The check-in
 * forms beside it stay as they are, each saving one schedule.
 */
export function TemplateSchedules() {
  const overview = useQuery({ queryKey: OVERVIEW, queryFn: api.queue });
  const q = overview.data;
  const witness = q?.me.startsWith('witness:') ?? false;
  const schedules = useQuery({ queryKey: SCHEDULES, queryFn: api.templateSchedules, enabled: witness });
  const [adding, setAdding] = useState(false);
  if (!witness || !q) return null;
  return (
    <section className={css.section} aria-label="Schedules">
      <h2 className={css.headingWitness}>SCHEDULES</h2>
      <p className={css.note}>Each opens one task from a house template at its time every day, on a resident's clock or the house's.</p>
      {schedules.isPending && <p className={css.note}>Reading…</p>}
      {schedules.isError && <p className={css.note}>The schedules could not be read.</p>}
      {schedules.data && schedules.data.schedules.length === 0 && <p className={css.note}>None set.</p>}
      {schedules.data?.schedules.map((s) => <Schedule key={`${s.clock.resident_id ?? 'house'}/${s.key}`} s={s} overview={q} />)}
      {(adding ? <ScheduleSheet overview={q} onDone={() => setAdding(false)} /> : (
        <div className={css.addRow}>
          <button type="button" className={css.addButton} onClick={() => setAdding(true)}>
            Add a schedule
          </button>
        </div>
      ))}
    </section>
  );
}

function Schedule({ s, overview: q }: { s: TemplateSchedule; overview: QueueOverview }) {
  const [editing, setEditing] = useState(false);
  const [confirming, setConfirming] = useState(false);
  const action = useAction([...HOUSE]);
  const name = (a: string) => q.members.find((m) => m.assignee === a)?.name ?? a;
  const holders = Object.entries(s.holders);
  return (
    <div className={css.card} aria-label={`Schedule ${s.key}`}>
      <div className={css.cardHead}>
        <span>
          {s.label}
          <span className={css.meta}> · {s.key}</span>
        </span>
        <span className={css.meta}>{s.time}</span>
      </div>
      <span className={css.meta}>
        {clockWords(s)} · template {s.template} · project {s.project} · {holdWords(s.holds)}
      </span>
      {holders.length > 0 && <span className={css.meta}>{holders.map(([role, a]) => `${ROLE_WORDS[role] ?? role}: ${name(a)}`).join(' · ')}</span>}
      {s.settings.length > 0 && <span className={css.meta}>{s.settings.map((x) => `${x.step} ${x.key}: ${Array.isArray(x.value) ? x.value.join(', ') : String(x.value)}`).join(' · ')}</span>}
      {s.last_day && <span className={css.meta}>last {s.last_day}{s.last_outcome ? `: ${s.last_outcome}` : ''}</span>}
      {editing ? (
        <ScheduleSheet overview={q} s={s} onDone={() => setEditing(false)} />
      ) : (
        <div className={css.addRow}>
          <button type="button" className={css.quiet} onClick={() => setEditing(true)}>
            Change
          </button>
          <button
            type="button"
            className={css.quiet}
            disabled={action.busy}
            onClick={() => (confirming ? void action.run(() => api.removeTemplateSchedule(s.key, s.clock, "removed from the house's Time").then(() => undefined)) : setConfirming(true))}
            onBlur={() => setConfirming(false)}
          >
            {confirming ? `Remove ${s.label}` : 'Remove'}
          </button>
        </div>
      )}
      {action.said?.refused && <p className={css.note}>That didn't go through: {action.said.text}</p>}
    </div>
  );
}

/**
 * A schedule's sheet: its label, time, clock, template and project, the
 * holders of the roles the template leaves open, and on a resident's
 * clock its holds; the settings its template's steps' plugins declare
 * (sunna/queue#36), each resident's own on a step held by each resident,
 * a blank one not given; that each task ends when the next opens, and for a
 * template with an influencer pass, a time well clear of midnight. A
 * template that cannot resolve every holder is refused, the server
 * naming the step.
 */
export function ScheduleSheet({ overview: q, s, onDone }: { overview: QueueOverview; s?: TemplateSchedule; onDone: () => void }) {
  const action = useAction([...HOUSE]);
  const residents = q.members.filter((m) => m.kind === 'resident');
  const projects = q.projects.filter((p) => p.status === 'open');
  const [label, setLabel] = useState(s?.label ?? '');
  const [time, setTime] = useState(s?.time ?? '');
  const [clock, setClock] = useState(s ? (s.clock.kind === 'resident' ? (s.clock.resident_id ?? 'house') : 'house') : 'house');
  const [template, setTemplate] = useState(s?.template ?? '');
  const [project, setProject] = useState(s?.project ?? '');
  const [holders, setHolders] = useState<Record<string, string>>(s?.holders ?? {});
  const [holds, setHolds] = useState(s?.holds ?? { quiet_hours: false, digest: false });
  const [values, setValues] = useState<Record<string, FieldValue>>(() => settingValues(s?.settings ?? []));
  const plugins = useQuery({ queryKey: [...OVERVIEW, 'plugins'], queryFn: api.activityPlugins });
  const chosen = q.templates.find((t) => t.name === template);
  const layers: QueueSpec[][] = chosen?.layers ?? [];
  const roles = openRoles(layers);
  const fields = settingFields(layers, plugins.data?.plugins ?? [], residents);
  const onResident = clock !== 'house';
  const key = s?.key ?? keyOf(label);
  const body = (): ScheduleBody => ({
    label: label.trim(),
    time,
    clock: onResident ? { kind: 'resident', resident_id: clock } : { kind: 'household' },
    template,
    project,
    holders: Object.fromEntries(roles.flatMap((r) => (holders[r] ? [[r, holders[r]]] : []))),
    // A schedule on the house's clock has neither hold (sunna/checkins#6).
    holds: onResident ? holds : { quiet_hours: false, digest: false },
    // Sent whole once the plugins are read; until then left out, which keeps what the schedule gave.
    ...(plugins.data ? { settings: settingsBody(fields, values) } : {}),
  });
  return (
    <form
      className={css.form}
      aria-label={s ? `Change ${s.label}` : 'Add a schedule'}
      onSubmit={(e) => {
        e.preventDefault();
        void action.run(() => api.setTemplateSchedule(key, body()).then(() => {
          onDone();
        }));
      }}
    >
      <div className={css.addRow}>
        <input className={css.time} value={label} maxLength={60} onChange={(e) => setLabel(e.target.value)} placeholder="Label" aria-label="Label" />
        <input type="time" className={css.time} value={time} onChange={(e) => setTime(e.target.value)} aria-label="Time" />
        <select className={css.time} value={clock} onChange={(e) => setClock(e.target.value)} aria-label="Clock">
          <option value="house">The house's clock</option>
          {residents.map((r) => (
            <option key={r.id} value={r.id}>
              {r.name}'s clock
            </option>
          ))}
        </select>
      </div>
      <div className={css.addRow}>
        <select className={css.time} value={template} onChange={(e) => setTemplate(e.target.value)} aria-label="Template">
          <option value="">Template…</option>
          {q.templates.map((t) => (
            <option key={t.name} value={t.name}>
              {t.name}
            </option>
          ))}
        </select>
        <select className={css.time} value={project} onChange={(e) => setProject(e.target.value)} aria-label="Project">
          <option value="">Project…</option>
          {projects.map((p) => (
            <option key={p.slug} value={p.slug}>
              {p.name}
            </option>
          ))}
        </select>
      </div>
      {roles.map((r) => (
        <div key={r} className={css.addRow}>
          <select className={css.time} value={holders[r] ?? ''} onChange={(e) => setHolders({ ...holders, [r]: e.target.value })} aria-label={`Holder: ${ROLE_WORDS[r] ?? r}`}>
            <option value="">{ROLE_WORDS[r] ?? r}: nobody</option>
            {holderChoices(q.members)
              .filter((h) => h.value !== 'unknown')
              .map((h) => (
                <option key={h.value} value={h.value}>
                  {h.label}
                </option>
              ))}
          </select>
        </div>
      ))}
      {fields.length > 0 && <p className={css.note}>Its steps' settings: a blank one is not given, and its step has its default.</p>}
      {fields.map((f) => (
        <div key={fieldId(f)} className={css.addRow}>
          {f.kind === 'boolean' ? (
            <label className={css.meta}>
              <input type="checkbox" checked={values[fieldId(f)] === true} onChange={(e) => setValues({ ...values, [fieldId(f)]: e.target.checked })} /> {f.label}
            </label>
          ) : (
            <input
              className={css.time}
              value={String(values[fieldId(f)] ?? '')}
              maxLength={f.bound ?? undefined}
              onChange={(e) => setValues({ ...values, [fieldId(f)]: e.target.value })}
              placeholder={f.kind === 'parts' ? `${f.label} (comma separated)` : f.label}
              aria-label={`Setting ${f.label}`}
            />
          )}
        </div>
      ))}
      {onResident && (
        <div className={css.addRow}>
          <label className={css.meta}>
            <input type="checkbox" checked={holds.quiet_hours} onChange={(e) => setHolds({ ...holds, quiet_hours: e.target.checked })} /> Hold through her quiet hours
          </label>
          <label className={css.meta}>
            <input type="checkbox" checked={holds.digest} onChange={(e) => setHolds({ ...holds, digest: e.target.checked })} /> Wait for her digest
          </label>
        </div>
      )}
      <p className={css.note}>{ENDS_LINE}</p>
      {drawsPass(layers) && <p className={css.note}>{template} draws an influencer pass, whose day is the day it draws: set a time well clear of midnight.</p>}
      <div className={css.addRow}>
        <button type="submit" className={css.addButton} disabled={!key || !label.trim() || !isTime(time) || !template || !project || action.busy}>
          Save
        </button>
        <button type="button" className={css.quiet} onClick={onDone}>
          Cancel
        </button>
      </div>
      {action.said?.refused && <p className={css.note}>That didn't go through: {action.said.text}</p>}
    </form>
  );
}
