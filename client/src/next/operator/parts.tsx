import { useState, type InputHTMLAttributes, type ReactNode } from 'react';
import * as ui from '../ui/parts';
import type { Said } from './useOp';
import * as css from './operator.css';

// The operator's dress of the shared parts (`../ui/parts`, client#15).

export function SaidLine({ said }: { said: Said }) {
  return <ui.Said said={said} className={css.said} refusedClassName={css.refused} />;
}

export function Card({ title, label, children }: { title: string; label: string; children: ReactNode }) {
  return (
    <ui.Card title={title} label={label} className={css.card} headingClassName={css.heading}>
      {children}
    </ui.Card>
  );
}

export function Field(props: InputHTMLAttributes<HTMLInputElement> & { label: string }) {
  return <ui.Field className={css.field} inputClassName={css.input} {...props} />;
}

/** A button that asks once more before it acts (the shared `Confirm`, client#15), in the operator's danger dress. */
export function Confirm(props: { label: string; confirm: string; onConfirm: () => void; disabled?: boolean }) {
  return <ui.Confirm {...props} className={css.danger} />;
}

/**
 * A row's revoke: the first press asks for the note the change records,
 * the second sends it. Nothing is revoked without a note.
 */
export function RevokeWithNote({ what, busy, onRevoke }: { what: string; busy: boolean; onRevoke: (note: string) => void }) {
  const [asking, setAsking] = useState(false);
  const [note, setNote] = useState('');
  if (!asking)
    return (
      <button type="button" className={css.button} disabled={busy} onClick={() => setAsking(true)}>
        Revoke
      </button>
    );
  return (
    <form
      className={css.inline}
      aria-label={`Revoke ${what}`}
      onSubmit={(e) => {
        e.preventDefault();
        if (note.trim()) onRevoke(note.trim());
      }}
    >
      <input className={css.input} aria-label={`Why revoke ${what}`} placeholder="Why (recorded)" value={note} onChange={(e) => setNote(e.target.value)} />
      <button type="submit" className={css.danger} disabled={busy || !note.trim()}>
        Revoke {what}
      </button>
      <button
        type="button"
        className={css.button}
        onClick={() => {
          setAsking(false);
          setNote('');
        }}
      >
        Cancel
      </button>
    </form>
  );
}
