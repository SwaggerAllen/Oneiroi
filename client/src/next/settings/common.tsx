import { useState, type InputHTMLAttributes, type ReactNode, type TextareaHTMLAttributes } from 'react';
import type { Said as SaidValue } from '../state/useAction';
import * as ui from '../ui/parts';
import * as css from './settings.css';

// Settings' dress of the shared parts (`../ui/parts`, client#15).

export function Said({ said }: { said: SaidValue }) {
  return <ui.Said said={said} className={css.said} refusedClassName={css.refused} />;
}

export function Card({ title, children, witness = false, label }: { title: string; children: ReactNode; witness?: boolean; label?: string }) {
  return (
    <ui.Card title={title} label={label ?? title} className={witness ? css.cardWitness : css.card} headingClassName={css.heading}>
      {children}
    </ui.Card>
  );
}

export function Field(props: InputHTMLAttributes<HTMLInputElement> & { label: string }) {
  return <ui.Field className={css.field} inputClassName={css.input} {...props} />;
}

export function TextArea({
  label,
  mono = false,
  ...rest
}: TextareaHTMLAttributes<HTMLTextAreaElement> & {
  label: string;
  mono?: boolean;
}) {
  return (
    <label className={css.field}>
      <span>{label}</span>
      <textarea className={mono ? css.textareaMono : css.textarea} rows={3} {...rest} />
    </label>
  );
}

export function Select({ label, value, onChange, children }: { label: string; value: string; onChange: (v: string) => void; children: ReactNode }) {
  return (
    <label className={css.field}>
      <span>{label}</span>
      <select className={css.input} value={value} onChange={(e) => onChange(e.target.value)}>
        {children}
      </select>
    </label>
  );
}

/** A destructive button that asks once more on the second tap, and forgets when focus leaves. */
export function Confirm({ label, confirm, onConfirm, disabled }: { label: string; confirm: string; onConfirm: () => void; disabled?: boolean }) {
  const [asking, setAsking] = useState(false);
  return (
    <button
      type="button"
      className={css.quiet}
      disabled={disabled}
      onClick={() => {
        if (!asking) return setAsking(true);
        setAsking(false);
        onConfirm();
      }}
      onBlur={() => setAsking(false)}
    >
      {asking ? confirm : label}
    </button>
  );
}
