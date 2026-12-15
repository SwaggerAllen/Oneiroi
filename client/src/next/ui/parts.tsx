import { useState, type InputHTMLAttributes, type ReactNode } from 'react';
import { whyFailed } from '../../api/client';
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

/**
 * A button that asks once more on the second tap, and forgets when focus
 * leaves: `label` first, then `confirm`, and only the second press acts.
 */
export function Confirm({ label, confirm, onConfirm, disabled, className }: { label: string; confirm: string; onConfirm: () => void; disabled?: boolean; className: string }) {
  const [asking, setAsking] = useState(false);
  return (
    <button
      type="button"
      className={className}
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

/**
 * A read that failed (a 5xx, the network, or the read timeout), said in
 * place of what it would have shown: what could not be read, why, and
 * Reload, which reads it again. `stale` says that what is still shown is
 * from before; a read that never answered shows nothing to keep.
 */
export function LoadFailed({
  what,
  error,
  onReload,
  stale = false,
  className,
  buttonClassName,
}: {
  what: string;
  error: unknown;
  /** Reads again; while what it returns is pending, the button says so. */
  onReload: () => unknown;
  stale?: boolean;
  className: string;
  buttonClassName: string;
}) {
  const [busy, setBusy] = useState(false);
  const reload = () => {
    setBusy(true);
    void Promise.resolve(onReload()).finally(() => setBusy(false));
  };
  return (
    <div role="alert" className={className}>
      <span>
        {what} could not be read: {whyFailed(error)}.{stale ? ' What is shown is from before.' : ''}
      </span>{' '}
      <button type="button" className={buttonClassName} onClick={reload} disabled={busy}>
        {busy ? 'Reloading…' : 'Reload'}
      </button>
    </div>
  );
}
