import type { ReactNode } from 'react';
import type { QueueAction } from '../../api/types';
import { missingWords } from './actionList';
import * as css from '../settings/settings.css';
import * as w from './work.css';

/** The reasons, under the buttons. */
export function Reasons({ lines }: { lines: { id: string; words: string }[] }) {
  if (lines.length === 0) return null;
  return (
    <div className={css.column} aria-label="Why not">
      {lines.map((l) => (
        <p key={l.id} id={l.id} className={css.meta}>
          {l.words}
        </p>
      ))}
    </div>
  );
}

/**
 * One action's button: pressed, it runs or opens its form; disabled by
 * the list, it stays focusable, aria-disabled, and names its reasons by
 * aria-describedby. A press in flight reads "Saving…". A held action
 * never wears the primary fill: it reads disabled, as a secondary.
 */
export function ActionButton({ a, label, onPress, primary = false, quiet = false, describedBy, saving = false, expanded }: { a: QueueAction; label: string; onPress: () => void; primary?: boolean; quiet?: boolean; describedBy?: string; saving?: boolean; expanded?: boolean }) {
  const held = !a.enabled;
  return (
    <button
      type="button"
      data-action={a.action}
      className={`${primary && !held ? css.primary : quiet ? css.quiet : css.secondary}${held ? ` ${w.held}` : ''}`}
      aria-disabled={held || saving ? 'true' : undefined}
      aria-describedby={held ? describedBy : undefined}
      aria-expanded={expanded}
      onClick={() => {
        if (!held && !saving) onPress();
      }}
    >
      {saving ? 'Saving…' : label}
    </button>
  );
}

/**
 * A form's confirm: it says what is missing while a required input is
 * empty, "Saving…" while the press is in flight, and its own words
 * otherwise; it presses only when nothing is missing, and until then
 * it never wears the primary fill.
 */
export function ConfirmButton({ label, missing, saving, onPress, primary = true }: { label: string; missing: string | null; saving: boolean; onPress: () => void; primary?: boolean }) {
  const held = !!missing || saving;
  return (
    <button
      type="button"
      className={`${primary && !missing ? css.primary : css.secondary}${missing ? ` ${w.held}` : ''}`}
      aria-disabled={held ? 'true' : undefined}
      onClick={() => {
        if (!held) onPress();
      }}
    >
      {saving ? 'Saving…' : missing ? missingWords(missing) : label}
    </button>
  );
}

/** What a move sends back or ends, said in its form (sunna#116, #131, #216). */
export function MoveConsequences({ a }: { a: QueueAction }) {
  return (
    <>
      {a.returns.length > 0 && <p className={css.meta}>Later work returns to waiting: {a.returns.join(', ')}.</p>}
      {a.ends_listen && <p className={css.meta}>This ends the listening.</p>}
    </>
  );
}

/** A form opened in a sheet under the row it was opened from (client#85). */
export function Sheet({ label, children, onClose }: { label: string; children: ReactNode; onClose: () => void }) {
  return (
    <div role="dialog" aria-label={label} className={w.formSheet}>
      <div className={w.top}>
        <p className={css.subheading}>{label}</p>
        <button type="button" className={css.quiet} onClick={onClose}>
          Cancel
        </button>
      </div>
      {children}
    </div>
  );
}

