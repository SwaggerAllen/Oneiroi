import type { ActivityPluginListed, QueueSpec, ScheduleSetting } from '../../api/types';
import { HOUSE } from './keys';

/** Under the queue's key, so the queue notice a schedule's write sends reads it again (pushed, never polled). */
export const SCHEDULES = [...HOUSE, 'queue', 'schedules'];
export const OVERVIEW = [...HOUSE, 'queue'];

/** The sheet's standing line (sunna/checkins#3): a task lasts until the next occurrence. */
export const ENDS_LINE = 'Each task ends when the next one opens: on a daily schedule, work still unfinished then is dropped with its task.';

/** A template's roles left open, for the schedule to fill (sunna/queue#36): a step with a role and no member named, other than each resident. */
export function openRoles(layers: QueueSpec[][]): string[] {
  return [...new Set(layers.flat().flatMap((s) => (!s.assignee && s.role && s.role !== 'unknown' && s.role !== 'each-resident' ? [s.role] : [])))];
}

/** Whether a template draws an influencer pass, for the advice about midnight (xenia#30). */
export const drawsPass = (layers: QueueSpec[][]) => layers.flat().some((s) => (s.plugin ?? '').startsWith('influencer.pass'));


/** A setting an activity's plugin declares (sunna/queue#36), as the plugins list names it. */
export type DeclaredSetting = ActivityPluginListed['activities'][number]['settings'][number];

/** The settings a step's plugin declares: its plugin by key, else the activity serving its verb (sunna/queue#27); none when the list holds neither. */
export function declaredFor(step: { plugin?: string | null; type?: string | null }, plugins: ActivityPluginListed[]): DeclaredSetting[] {
  const activities = plugins.flatMap((p) => p.activities);
  const key = step.plugin?.split('@')[0];
  const found = key ? activities.find((a) => a.key.split('@')[0] === key) : activities.find((a) => a.verbs.includes(step.type ?? ''));
  return found?.settings ?? [];
}

/** One setting a schedule may give: at a template position, or one resident's own on a step held by each resident. */
export interface SettingField extends DeclaredSetting {
  step: string;
  /** The words beside its field: its step and, for one resident's, her name. */
  label: string;
}

/** Every setting a template's steps declare, each resident's own on a step held by each resident (sunna/queue#36). */
export function settingFields(layers: QueueSpec[][], plugins: ActivityPluginListed[], residents: { assignee: string; name: string }[]): SettingField[] {
  return layers.flatMap((layer, i) =>
    layer.flatMap((s, j) => {
      const at = `${i + 1}.${j + 1}`;
      const declared = declaredFor(s, plugins);
      const steps = !s.assignee && s.role === 'each-resident' ? residents.map((r) => ({ step: `${at}/${r.assignee}`, who: `${r.name}'s ` })) : [{ step: at, who: '' }];
      return steps.flatMap(({ step, who }) => declared.map((d) => ({ ...d, step, label: `${at} ${s.name ?? s.type} · ${who}${d.key}` })));
    }),
  );
}

/** A field's value as the form holds it: text, or a checkbox's state. */
export type FieldValue = string | boolean;
export const fieldId = (f: { step: string; key: string }) => `${f.step}#${f.key}`;

/** The form's values made what a schedule sends; a blank one is not given. Parts are written comma separated. */
export function settingsBody(fields: SettingField[], values: Record<string, FieldValue>): ScheduleSetting[] {
  return fields.flatMap((f): ScheduleSetting[] => {
    const v = values[fieldId(f)];
    if (v === undefined || v === '') return [];
    if (f.kind === 'boolean') return [{ step: f.step, key: f.key, value: v === true }];
    const text = String(v).trim();
    if (!text) return [];
    if (f.kind === 'integer') return [{ step: f.step, key: f.key, value: Number(text) }];
    if (f.kind === 'parts') return [{ step: f.step, key: f.key, value: text.split(',').map((p) => p.trim()).filter(Boolean) }];
    return [{ step: f.step, key: f.key, value: text }];
  });
}

/** A schedule's settings as the form's values. */
export function settingValues(settings: ScheduleSetting[]): Record<string, FieldValue> {
  return Object.fromEntries(settings.map((s) => [fieldId(s), typeof s.value === 'boolean' ? s.value : Array.isArray(s.value) ? s.value.join(', ') : String(s.value ?? '')]));
}
