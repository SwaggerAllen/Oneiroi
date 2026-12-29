import { useQuery } from '@tanstack/react-query';
import { useEffect, useState } from 'react';
import type { GateAct, GateDrop, GateOffer, GateRow, GateSheet, QueueActivity, QueueOverview, QueueTaskPage } from '../../api/types';
import { Field, Said, Select, TextArea } from '../settings/common';
import * as css from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { holderChoices, nameOf, type Names } from './queueText';
import { useQueueSpace } from './queueSpace';
import { dropLine, dropReady, gateLine } from './gateText';
import * as w from './work.css';

/**
 * The gate sheet (sunna/queue#29, #30; screen:next-house): each review
 * with its state, the actor and note behind it and the one action valid
 * now, a gate added at any layer the act would take one, and the Dropped
 * list with Add a gate here. What is valid is the server's, decided by
 * the same check the gate act refuses by: a row offers an action, shows
 * it refused in the server's words, or leaves it out. A drop is a
 * witness's alone; every add and drop carries a note.
 */
export function GateSheetView({ sheet, names, overview, busy, onAct }: { sheet: GateSheet; names: Names; overview: QueueOverview; busy: boolean; onAct: (gate: GateAct, done: () => void) => void }) {
  const [open, setOpen] = useState<null | { kind: 'drop'; row: GateRow } | { kind: 'after'; row: GateRow } | { kind: 'at' } | { kind: 'here'; drop: GateDrop }>(null);
  const witness = overview.me.startsWith('witness:');
  const close = () => setOpen(null);
  const name = (who: string) => nameOf(names, who);
  const positions = sheet.add_at.filter((p) => p.offered).map((p) => p.position);
  return (
    <div className={css.column} aria-label="Gates">
      {sheet.reviews.length === 0 && <p className={css.note}>No reviews on it.</p>}
      <ul className={css.list} aria-label="Its reviews">
        {sheet.reviews.map((r) => (
          <li key={r.act_id} className={css.column} aria-label={`Gate ${r.act_id}`}>
            <span>
              {r.act_id}
              {r.name ? ` · ${r.name}` : ''}
              {r.holder ? ` · ${name(r.holder)}` : ''}
              {r.guards.length > 0 ? <span className={css.meta}> · in front of {r.guards.join(', ')}</span> : null}
            </span>
            <span className={css.meta}>{gateLine(r, name)}</span>
            <div className={css.row}>
              <Offer offer={r.drop} label="Drop…" show={witness} busy={busy} onClick={() => setOpen({ kind: 'drop', row: r })} />
              <Offer offer={r.add} label="Add a gate after" busy={busy} onClick={() => setOpen({ kind: 'after', row: r })} />
            </div>
            {open?.kind === 'drop' && open.row.act_id === r.act_id && <DropForm row={r} busy={busy} onCancel={close} onSave={(note) => onAct({ change: 'drop', review: r.act_id, note }, close)} />}
            {open?.kind === 'after' && open.row.act_id === r.act_id && (
              <AddForm title={`A gate after ${r.act_id}`} overview={overview} names={names} busy={busy} onCancel={close} onSave={(f) => onAct({ change: 'add', position: r.layer + 1, spec: f.spec, note: f.note }, close)} />
            )}
          </li>
        ))}
      </ul>
      {positions.length > 0 && (
        <div className={css.row}>
          <button type="button" className={css.secondary} disabled={busy} onClick={() => setOpen({ kind: 'at' })}>
            Add a gate…
          </button>
        </div>
      )}
      {open?.kind === 'at' && (
        <AddForm
          title="A gate at a layer"
          overview={overview}
          names={names}
          busy={busy}
          positions={positions}
          onCancel={close}
          onSave={(f) => onAct({ change: 'add', position: f.position ?? positions[positions.length - 1], spec: f.spec, note: f.note }, close)}
        />
      )}
      {sheet.dropped.length > 0 && (
        <>
          <h3 className={css.subheading}>Dropped</h3>
          <ul className={css.list} aria-label="Dropped">
            {sheet.dropped.map((d) => (
              <li key={d.drop_id} className={css.column} aria-label={`Drop ${d.drop_id}`}>
                <span>
                  {d.review.act_id ?? d.drop_id}
                  {d.guarded.length > 0 ? ` · it guarded ${d.guarded.join(', ')}` : ''}
                </span>
                <span className={css.meta}>{dropLine(d, name)}</span>
                {d.ended && <span className={css.meta}>{`ended by ${d.ended.by ? name(d.ended.by) : 'someone'}${d.ended.review ? `, adding ${d.ended.review}` : ''}`}</span>}
                {!d.ended && <Offer offer={d.add_here} label="Add a gate here" busy={busy} onClick={() => setOpen({ kind: 'here', drop: d })} />}
                {open?.kind === 'here' && open.drop.drop_id === d.drop_id && (
                  <AddForm
                    title={`A gate in front of ${d.guarded.join(', ')}`}
                    overview={overview}
                    names={names}
                    busy={busy}
                    onCancel={close}
                    onSave={(f) => onAct({ change: 'add', guards: d.guarded[0], spec: f.spec, note: f.note }, close)}
                  />
                )}
              </li>
            ))}
          </ul>
        </>
      )}
    </div>
  );
}

/** An action as the server offers it: a button, its refusal in the server's words, or nothing. */
function Offer({ offer, label, show = true, busy, onClick }: { offer: GateOffer; label: string; show?: boolean; busy: boolean; onClick: () => void }) {
  if (offer.offered && show)
    return (
      <button type="button" className={css.secondary} disabled={busy} onClick={onClick}>
        {label}
      </button>
    );
  if (offer.refusal) return <span className={css.meta}>{`${label.replace('…', '')}: ${offer.refusal}`}</span>;
  return null;
}


/**
 * The drop sheet: the note, and where the guarded plugin words what a
 * drop means (xenia#29), those words, Save staying disabled until they
 * have been shown.
 */
function DropForm({ row, busy, onCancel, onSave }: { row: GateRow; busy: boolean; onCancel: () => void; onSave: (note: string) => void }) {
  const [note, setNote] = useState('');
  const [shown, setShown] = useState(false);
  return (
    <div className={css.column} aria-label={`Drop ${row.act_id}`}>
      {row.drop_consequence && <Consequence words={row.drop_consequence} onShown={() => setShown(true)} />}
      <TextArea cite label="Why it is dropped" value={note} onChange={(e) => setNote(e.target.value)} />
      <div className={css.row}>
        <button type="button" className={css.primary} disabled={busy || !dropReady(note, row.drop_consequence, shown)} onClick={() => onSave(note.trim())}>
          Save the drop
        </button>
        <button type="button" className={css.quiet} onClick={onCancel}>
          Cancel
        </button>
      </div>
    </div>
  );
}

/** The consequence, telling the sheet once it is on the page. */
function Consequence({ words, onShown }: { words: string; onShown: () => void }) {
  useEffect(() => onShown(), [onShown]);
  return (
    <p className={css.warn} role="note" aria-label="What dropping it means">
      {words}
    </p>
  );
}

type AddFields = { spec: { assignee: string; name: string }; note: string; position?: number };

/** Adding a gate: its holder, its name, at a layer where one is chosen, and a required note. */
function AddForm({
  title,
  overview,
  names,
  busy,
  positions,
  onCancel,
  onSave,
}: {
  title: string;
  overview: QueueOverview;
  names: Names;
  busy: boolean;
  positions?: number[];
  onCancel: () => void;
  onSave: (f: AddFields) => void;
}) {
  const [assignee, setAssignee] = useState('');
  const [name, setName] = useState('Review');
  const [position, setPosition] = useState(positions ? String(positions[positions.length - 1]) : '');
  const [note, setNote] = useState('');
  return (
    <div className={css.column} aria-label={title}>
      <span className={css.meta}>{title}</span>
      {positions && (
        <Select label="At layer" value={position} onChange={setPosition}>
          {positions.map((p) => (
            <option key={p} value={String(p)}>
              {p}
            </option>
          ))}
        </Select>
      )}
      <Select label="Held by" value={assignee} onChange={setAssignee}>
        <option value="">Choose…</option>
        {holderChoices(overview.members, 'review').map((h) => (
          <option key={h.value} value={h.value}>
            {nameOf(names, h.value) === h.value ? h.label : nameOf(names, h.value)}
          </option>
        ))}
      </Select>
      <Field label="Its name" value={name} onChange={(e) => setName(e.target.value)} />
      <TextArea cite label="Why it is added" value={note} onChange={(e) => setNote(e.target.value)} />
      <div className={css.row}>
        <button
          type="button"
          className={css.primary}
          disabled={busy || !assignee || !name.trim() || !note.trim()}
          onClick={() => onSave({ spec: { assignee, name: name.trim() }, note: note.trim(), ...(positions ? { position: Number(position) } : {}) })}
        >
          Add the gate
        </button>
        <button type="button" className={css.quiet} onClick={onCancel}>
          Cancel
        </button>
      </div>
    </div>
  );
}

/** Change gates… on a task's page (sunna/queue#29): the sheet, its acts on the task. */
export function TaskGates({ number, page, names, overview, startOpen = false }: { number: number; page: QueueTaskPage; names: Names; overview: QueueOverview; startOpen?: boolean }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const act = useAct();
  const [open, setOpen] = useState(startOpen);
  const sheet = page.gates;
  if (!sheet) return null;
  return (
    <section className={css.card} aria-label="Change gates">
      <div className={css.row}>
        <button type="button" className={css.secondary} aria-expanded={open} onClick={() => setOpen(!open)}>
          {open ? 'Close the gates' : 'Change gates…'}
        </button>
      </div>
      {open && (
        <GateSheetView
          sheet={sheet}
          names={names}
          overview={overview}
          busy={act.busy}
          onAct={(gate, done) => void act.run(() => qa.queueGate(number, gate).then(() => (done(), gateSaid(gate, `task #${number}`))), QUEUE)}
        />
      )}
      <Said said={act.said} />
    </section>
  );
}

/** Change gates… on a template: its sheet read from the template, tasks opened afterwards taking the change. */
export function TemplateGates({ name, names, overview }: { name: string; names: Names; overview: QueueOverview }) {
  const { key: QUEUE, api: qa } = useQueueSpace();
  const act = useAct();
  const [open, setOpen] = useState(false);
  const sheet = useQuery({ queryKey: [...QUEUE, 'template', name, 'gates'], queryFn: () => qa.queueTemplateGates(name), enabled: open });
  return (
    <section className={css.card} aria-label="Change gates">
      <h2 className={css.heading}>Gates</h2>
      <p className={css.note}>Its reviews change only here, one attributed act each: tasks opened afterwards take the change, and open tasks keep theirs.</p>
      <div className={css.row}>
        <button type="button" className={css.secondary} aria-expanded={open} onClick={() => setOpen(!open)}>
          {open ? 'Close the gates' : 'Change gates…'}
        </button>
      </div>
      {open && sheet.isPending && <p className={css.note}>Reading…</p>}
      {open && sheet.isError && <p className={css.refused}>Its gates could not be read.</p>}
      {open && sheet.data && (
        <GateSheetView
          sheet={sheet.data}
          names={names}
          overview={overview}
          busy={act.busy}
          onAct={(gate, done) => void act.run(() => qa.queueTemplateGate(name, gate).then(() => (done(), gateSaid(gate, name))), QUEUE)}
        />
      )}
      <Said said={act.said} />
    </section>
  );
}

const gateSaid = (gate: GateAct, on: string) => (gate.change === 'drop' ? `${gate.review} is dropped from ${on}.` : `A gate is added to ${on}.`);

/**
 * An activity's plugin and its suggested reviews (sunna/queue#27, #29):
 * the suggestion is advice, applied by a person with the gate act.
 */
export function PluginFacts({ a, onGates }: { a: QueueActivity; onGates?: () => void }) {
  const suggested = a.suggested_reviews ?? [];
  if (!a.plugin && suggested.length === 0) return null;
  return (
    <>
      {a.plugin && <p className={w.meta}>plugin {a.plugin}</p>}
      {suggested.map((s) => (
        <p key={s.words} className={css.note} aria-label="A suggested review">
          {s.words} It is advice: a review is added only with the gate act.{' '}
          {onGates && (
            <button type="button" className={css.quiet} onClick={onGates}>
              Change gates…
            </button>
          )}
        </p>
      ))}
    </>
  );
}

/**
 * A step's settings (sunna/queue#36): their values to its holder and the
 * witnesses; anyone else sees that each is set, never what it says (A86).
 */
export function StepSettings({ a }: { a: QueueActivity }) {
  const settings = a.settings ?? [];
  if (settings.length === 0) return null;
  return (
    <section className={css.card} aria-label="Its settings">
      <h2 className={css.heading}>Settings</h2>
      <ul className={css.list}>
        {settings.map((s) => (
          <li key={s.key} className={css.row}>
            <span>{s.key}</span>
            <span className={css.meta}>
              {!s.set ? 'not set' : s.readable ? (s.value ?? '') : 'set'}
              {s.witness_only ? " · a witness's to set" : ''}
            </span>
          </li>
        ))}
      </ul>
    </section>
  );
}
