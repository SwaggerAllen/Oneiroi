import { WithCite } from '../shell/picker/CitePlus';
import { draftKey, useDraft } from '../state/drafts';
import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import { humanPath } from './paths';
import { ScrollArea } from '../shell/ScrollArea';
import { useSubject } from '../state/resident';
import * as css from './records.css';
import { recordsKey } from './keys';
import { meKey } from '../state/keys';
import { useAction } from '../state/useAction';

/**
 * A document of yours, in the folder named for you, human/<name>/
 * (seshat#33, #81): in a resident's records she reads it and never edits
 * it; in the house every member reads it. The first time, it asks the
 * name you go by (gaia#45), which the folder is named for.
 */
export function AddDocument({
  residentId,
  house = false,
  onAdded,
  onBack,
}: {
  residentId: string;
  /** The household's repository rather than a resident's. */
  house?: boolean;
  onAdded: (path: string) => void;
  onBack: () => void;
}) {
  const { name: who } = useSubject();
  const me = useQuery({ queryKey: meKey(), queryFn: api.me });
  // A draft until it is added (client#31), in the house's records or hers.
  const owner = house ? 'house' : residentId;
  const [name, setName, clearName] = useDraft(draftKey(owner, 'new', 'name'));
  const [content, setContent, clearContent] = useDraft(draftKey(owner, 'new'));
  const folder = me.data?.folder ?? null;
  const path = folder ? humanPath(name, folder) : null;
  const add = useAction(house ? ['household', 'files'] : recordsKey(residentId));
  const where = house ? 'the house, where every member reads it' : `${who}'s records, where she reads it and never edits it`;

  return (
    <ScrollArea label="Add a document of yours">
      <div className={css.viewer}>
        <button type="button" className={css.back} onClick={onBack}>
          ‹ Records
        </button>
        <h1 className={css.title}>A document of yours</h1>
        {me.isPending ? (
          <p className={css.note}>Reading…</p>
        ) : folder === null ? (
          <NameFirst />
        ) : (
          <>
            <p className={css.note}>
              It goes in your folder, human/{folder}/, in {where}. You can remove it later.
            </p>
            <input id="add-name" className={css.input} value={name} onChange={(e) => setName(e.target.value)} placeholder="my-substack-post" aria-label="Name" />
            {name.trim() !== '' && <p className={css.meta}>{path ?? 'Letters, digits, dots, dashes and underscores only.'}</p>}
            <WithCite value={content} onChange={setContent}>
              <textarea id="add-content" className={css.editor} value={content} onChange={(e) => setContent(e.target.value)} aria-label="The document" />
            </WithCite>
            <div className={css.restore}>
              <button
                type="button"
                className={css.action}
                disabled={!path || !content.trim() || add.busy}
                onClick={() =>
                  void add.run(() =>
                    (house ? api.householdPost({ kind: 'human', path: path as string, content }) : api.writeDocument(residentId, path as string, content)).then(() => {
                      clearName();
                      clearContent();
                      onAdded(path as string);
                    }),
                  )
                }
              >
                Add it
              </button>
            </div>
            {add.said && <p className={css.note}>{add.said.text}</p>}
          </>
        )}
      </div>
    </ScrollArea>
  );
}

/** The name a witness goes by, asked once before their first document (gaia#45). */
function NameFirst() {
  const [name, setName] = useState('');
  const save = useAction(meKey());
  return (
    <>
      <p className={css.note}>
        First, the name you go by. Your documents go in a folder named for it, and the household calls you by it. You can change it in Settings.
      </p>
      <input id="witness-name" className={css.input} value={name} onChange={(e) => setName(e.target.value)} placeholder="Andrew" aria-label="Your name" />
      <div className={css.restore}>
        <button type="button" className={css.action} disabled={!name.trim() || save.busy} onClick={() => void save.run(() => api.nameWitness(name.trim()).then(() => undefined))}>
          Use this name
        </button>
      </div>
      {save.said && <p className={css.note}>{save.said.text}</p>}
    </>
  );
}
