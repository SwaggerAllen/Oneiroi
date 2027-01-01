import { canonical, formOf, isServer, parse, STORED, withExtension, type Spelling, type Form } from './citation';

export type CitationResult = { ok: string } | { error: string };
export type Parts = { scope: string; kind: string; target: string | number | null | undefined; pin?: string | null; history?: boolean };

export const threadId = (path: string) => path.replace(/^threads\//, '');

export function documentParts(path: string, content?: string | null) {
  const [kind, ...rest] = path.split('/');
  if (kind === 'external' && rest[0] === 'web') return { kind: 'web', target: rest[1]?.split(/[-.]/)[0] };
  if (kind === 'external' && rest[0] === 'doc') {
    const key = /^key: (.+)$/m.exec(content?.split('\n---\n')[0] ?? '')?.[1];
    const file = rest.slice(1).join('/');
    return { kind: 'doc', target: key && file === key + '.md' ? key : file };
  }
  return rest.length ? { kind, target: rest.join('/') } : { kind: 'root', target: path };
}

const invalid = "This id isn't a valid citation";
const unnamed = 'This server has no name yet (APSU_SERVER_NAME), so no citation can be formed';

// client#73. Keep this inventory independent of the grammar so additions must be reviewed.
export const reviewed = 6;
type Pin = 'required' | 'none' | 'optional';
type Row = { form: Form; kind: string; pin: Pin; sample: string; needsName: boolean; control: boolean; nested: boolean };
function rows(form: Form, pin: Pin, kinds: string, sample: string, nested = false, control = true): Row[] {
  return kinds.split(' ').map((kind) => ({ form, kind, pin, sample, needsName: form !== 'code', control, nested }));
}
export const coverage = [
  ...rows('resident', 'required', '* keepsake root goals', 'notes.md'),
  ...rows('resident', 'required', 'doc', 'github/owner/repo/notes.md'),
  ...rows('resident', 'required', 'web', '123456789abcdef0'),
  ...rows('resident', 'required', 'folder', 'work/project/'),
  ...rows('resident', 'none', 'bookmark position prediction date habit seed soul commitment figure letter self_letter message reply_draft', '42'),
  ...rows('resident', 'none', 'noun alias observation statement candidate', 'oak'),
  // T337. Resolution cannot open her whole thread yet.
  ...rows('resident', 'none', 'thread', 'ours', false, false),
  ...rows('resident', 'none', 'thread', 'ours/2', true),
  ...rows('resident', 'none', 'transcript', 'session'),
  ...rows('resident', 'none', 'transcript', 'session/turn', true),
  ...(['house', 'succession'] as const).flatMap((form) => [
    ...rows(form, 'required', 'doc', 'shared/a.md'),
    ...rows(form, 'required', 'thread', 'our-thread'),
    ...rows(form, 'none', 'task', '12'),
    ...rows(form, 'none', 'step', '12.1'),
    ...rows(form, 'none', 'question', '12.1/q1'),
  ]),
  ...rows('house', 'required', 'thread', 'our-thread/1', true),
  ...rows('succession', 'none', 'thread', 'our-thread/1', true, false),
  ...rows('code', 'none', 'pr', '310'),
  ...rows('code', 'required', 'file', 'lib/a.ex'),
  ...rows('code', 'optional', 'decision', 'systems/apsu/64'),
  ...rows('code', 'optional', 'section', 'design/oneiroi-spec/9'),
];

export function rowFor(form: Form, kind: string, ref: string) {
  const nested = (kind === 'thread' || kind === 'transcript') && ref.includes('/');
  const row = coverage.find((r) => r.form === form && r.kind === kind && r.nested === nested);
  if (row || form !== 'resident' || kind === 'thread' || STORED.records.has(kind)) return row;
  return coverage.find((r) => r.kind === '*');
}

export function hasControl(scope: string, kind: string, target: Parts['target']) {
  // An absent or invalid id still needs a disabled control.
  return !target || rowFor(formOf(scope), kind, String(target))?.control !== false;
}

// client#70. Construct the full form first. Read it back to reject parts
// that would change the target, introduce an anchor or truncate a pin.
export function buildCitation({ scope, kind, target, pin = null, history }: Parts, server: string | null): CitationResult {
  const form = formOf(scope);
  if (form !== 'code' && !isServer(server)) return { error: unnamed };
  if (scope === 'house/') return { error: 'This house has no name for citations yet' };
  if (!target && kind === 'transcript') return { error: 'This turn has no id loaded; reload' };
  if (!scope || !target) return { error: invalid };
  const row = rowFor(form, kind, String(target));
  if (!row?.control) return { error: invalid };
  const outside = form === 'resident' && (kind === 'web' || kind === 'doc');
  if (row.pin === 'required' && !pin)
    return {
      error: history
        ? "This version isn't committed yet"
        : outside
          ? "No commit of this resident's repository loaded for this copy; reload"
          : 'No commit loaded for this view; reload',
    };
  if (row.pin === 'none' && pin !== null) return { error: invalid };
  const doc = row.pin === 'required' && !outside && form !== 'code' && kind !== 'thread' && kind !== 'folder';
  const ref = doc ? withExtension(String(target)) : String(target);
  const text = `${scope}${row.needsName ? '@' + server : ''}:${kind}/${ref}${pin ? '@' + pin : ''}`;
  const o = parse(text, STORED);
  if (!o || o.malformed || o.scope !== scope || o.kind !== kind || o.ref !== ref || o.pin !== pin || o.anchor || spellings[o.spelling] !== 'copy') return { error: invalid };
  const result = canonical(o, server);
  return 'ok' in result && result.ok === text ? result : { error: invalid };
}

export const spellings: Record<Spelling, 'copy' | 'expand' | 'disabled'> = {
  canonical: 'copy',
  full: 'copy',
  short: 'expand',
  turn_anchor: 'expand',
  sequence: 'disabled',
  legacy: 'expand',
  address: 'expand',
  short_task: 'expand',
  short_decision: 'expand',
  short_section: 'expand',
};
