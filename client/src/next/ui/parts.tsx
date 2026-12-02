import type { InputHTMLAttributes, ReactNode } from 'react';
import type { Said as SaidValue } from '../state/useAction';

// The small parts every card-shaped page draws (client#15): one of each,
// dressed by the page that uses it. Settings and the operator's surface
// look different and are built the same, so the look is the caller's
// classes and the structure is here.

/** What an act did, or its refusal, as a status line; nothing before it says anything. */
export function Said({ said, className, refusedClassName }: { said: SaidValue; className: string; refusedClassName: string }) {
  if (!said) return null;
  return (
    <p role="status" className={said.refused ? refusedClassName : className}>
      {said.text}
    </p>
  );
}

/** A titled section, labelled for a screen reader by `label`. */
export function Card({ title, label, className, headingClassName, children }: { title: string; label: string; className: string; headingClassName: string; children: ReactNode }) {
  return (
    <section className={className} aria-label={label}>
      <h2 className={headingClassName}>{title}</h2>
      {children}
    </section>
  );
}

/** A labelled text input. */
export function Field({ label, className, inputClassName, ...rest }: InputHTMLAttributes<HTMLInputElement> & { label: string; inputClassName: string }) {
  return (
    <label className={className}>
      <span>{label}</span>
      <input className={inputClassName} {...rest} />
    </label>
  );
}
