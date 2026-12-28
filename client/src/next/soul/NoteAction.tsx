import { WithCite } from '../shell/picker/CitePlus';
import { draftKey, useDraft } from '../state/drafts';
import { useState } from 'react';
import { useSubject } from '../state/resident';
import * as css from './soul.css';
import { residentKey } from '../state/keys';
import { useAction } from '../state/useAction';

/**
 * A consent-shaped action: the button opens a note, and the action goes
 * only with the note (every such route takes one, and she reads it).
 * After it lands, the area's queries are read again.
 */
export function NoteAction({
  label,
  confirm,
  placeholder,
  run,
  area,
  primary = false,
  optional = false,
  item,
}: {
  label: string;
  confirm: string;
  placeholder: string;
  run: (note: string) => Promise<unknown>;
  /** The query area to read again, under residentKey(id, ...area). */
  area: string[];
  primary?: boolean;
  /** A note the route does not require. */
  optional?: boolean;
  /** Which of a list's items it acts on, for its draft (client#31): the label and area name the rest. */
  item?: string | number;
}) {
  const { id } = useSubject();
  // The note is a draft (client#31): open again on one, cleared once it went through.
  const [note, setNote] = useDraft(draftKey(id, 'note', ...area, label, item ?? ''));
  const [open, setOpen] = useState(note !== '');
  const act = useAction(residentKey(id, ...area));
  const go = () =>
    void act.run(() =>
      run(note.trim()).then(() => {
        setOpen(false);
        setNote('');
      }),
    );
  if (!open)
    return (
      <button type="button" className={primary ? css.primary : css.small} onClick={() => setOpen(true)}>
        {label}
      </button>
    );
  return (
    <div className={css.decision}>
      <WithCite value={note} onChange={setNote}>
        <textarea className={css.noteBox} value={note} onChange={(e) => setNote(e.target.value)} placeholder={placeholder} aria-label={`Note: ${label}`} rows={2} />
      </WithCite>
      <div className={css.buttons}>
        <button type="button" className={css.primary} disabled={(!optional && !note.trim()) || act.busy} onClick={go}>
          {confirm}
        </button>
        <button
          type="button"
          className={css.secondary}
          onClick={() => {
            setOpen(false);
            setNote('');
          }}
        >
          Cancel
        </button>
      </div>
      {act.said && <p className={css.note}>That didn't go through: {act.said.text}</p>}
    </div>
  );
}

/** A page on Soul's stack: back, a title, a line under it. */
export function PageHead({ title, lead, onBack }: { title: string; lead?: string; onBack: () => void }) {
  return (
    <>
      <button type="button" className={css.back} onClick={onBack}>
        ‹ Soul
      </button>
      <h1 className={css.title}>{title}</h1>
      {lead && <p className={css.lead}>{lead}</p>}
    </>
  );
}
