import { useRef, type ChangeEvent, type InputHTMLAttributes, type ReactNode, type TextareaHTMLAttributes } from 'react';
import { CitePlus } from '../shell/picker/CitePlus';
import * as picker from '../shell/picker/picker.css';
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
  cite = false,
  ...rest
}: TextareaHTMLAttributes<HTMLTextAreaElement> & {
  label: string;
  mono?: boolean;
  /** The citation picker's "+" beside it (client#47); `{ filter: false }` hides its reach filter. */
  cite?: boolean | { filter: boolean };
}) {
  const box = useRef<HTMLTextAreaElement>(null);
  const field = (
    <label className={css.field}>
      <span>{label}</span>
      <textarea ref={box} className={mono ? css.textareaMono : css.textarea} rows={3} {...rest} />
    </label>
  );
  if (!cite) return field;
  // Insert is the input's own setter, called once: its onChange, given the new text as a keystroke's event would carry it.
  const set = (text: string) => rest.onChange?.({ target: { value: text }, currentTarget: { value: text } } as ChangeEvent<HTMLTextAreaElement>);
  return (
    <div className={picker.withPlus}>
      <div className={picker.grow}>{field}</div>
      {!rest.disabled && <CitePlus target={box} value={String(rest.value ?? '')} onChange={set} filter={cite === true || cite.filter} />}
    </div>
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
export function Confirm(props: { label: string; confirm: string; onConfirm: () => void; disabled?: boolean }) {
  return <ui.Confirm {...props} className={css.quiet} />;
}
