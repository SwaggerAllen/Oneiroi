import { WithCite } from '../shell/picker/CitePlus';
import { draftKey, useDraft } from '../state/drafts';
import { useQuery } from '@tanstack/react-query';
import { api } from '../../api/client';
import { ScrollArea } from '../shell/ScrollArea';
import { useSubject } from '../state/resident';
import { PageHead } from './NoteAction';
import * as css from './soul.css';
import { soulKey } from './keys';
import { useAction } from '../state/useAction';

/**
 * Proposing an edit to one identity file (agathos-daimon; ui-parity #11).
 * After first contact the write is a proposal with a note, which she
 * accepts or declines; she edits her own files directly. Records'
 * editor pattern without the lease: the file is hers, and your words
 * are kept as the proposal rather than written over hers.
 */
export function FileEdit({ file, onDone }: { file: string; onDone: () => void }) {
  const { id, name } = useSubject();
  const files = useQuery({ queryKey: soulKey(id, 'files'), queryFn: () => api.files(id) });
  // A file not written yet starts empty.
  const current = files.data ? (files.data.find((f) => f.name === file)?.content ?? '') : undefined;
  // Your words are a draft (client#31), kept until proposed or discarded; until you type, the file as it stands.
  const [text, setText, clearText] = useDraft(draftKey(id, 'soul-edit', file), current ?? '');
  const [note, setNote, clearNote] = useDraft(draftKey(id, 'soul-edit', file, 'note'));
  const value = current === undefined ? null : text;
  const propose = useAction(soulKey(id));
  // Once it has gone through, the page says what came of it and offers only the way back.
  const said = propose.said && !propose.said.refused ? propose.said.text : null;
  const changed = value !== null && current !== undefined && value !== current;

  return (
    <ScrollArea label={`Proposing an edit to ${file}`}>
      <div className={css.page}>
        <PageHead title={file} lead={`Your edit goes to ${name} as a proposal with your note. She accepts or declines it; the file changes only if she accepts.`} onBack={onDone} />
        {files.isPending && <p className={css.note}>Reading…</p>}
        {said ? (
          <>
            <p className={css.said} role="status">
              {said}
            </p>
            <div className={css.buttons}>
              <button type="button" className={css.secondary} onClick={onDone}>
                Back to Soul
              </button>
            </div>
          </>
        ) : (
          <>
            <WithCite disabled={value === null} value={value ?? ''} onChange={setText}>
              <textarea
                className={css.editor}
                rows={20}
                value={value ?? ''}
                disabled={value === null}
                onChange={(e) => setText(e.target.value)}
                aria-label={`${file}, as you propose it`}
              />
            </WithCite>
            <WithCite value={note} onChange={setNote}>
              <textarea className={css.noteBox} rows={2} value={note} onChange={(e) => setNote(e.target.value)} placeholder={`What you changed, and why, for ${name} to read`} aria-label="Note" />
            </WithCite>
            <div className={css.buttons}>
              <button
                type="button"
                className={css.primary}
                disabled={!changed || !note.trim() || propose.busy}
                onClick={() =>
                  void propose.run(() =>
                    api
                      .proposeFile(id, file, value ?? '', note.trim())
                      .then((r) => (clearText(), clearNote(), r?.ref ? `Proposed to ${name}. Until she answers, ${file} stays as it is.` : `${file} is written.`)),
                  )
                }
              >
                Propose to {name}
              </button>
              <button
                type="button"
                className={css.secondary}
                onClick={() => {
                  clearText();
                  clearNote();
                  onDone();
                }}
              >
                {changed ? 'Discard' : 'Close'}
              </button>
            </div>
            {propose.said?.refused && <p className={css.note}>That didn't go through: {propose.said.text}</p>}
          </>
        )}
      </div>
    </ScrollArea>
  );
}
