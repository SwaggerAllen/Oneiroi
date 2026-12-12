import { useState } from 'react';
import { Button, Dialog, DialogTrigger, Popover } from 'react-aria-components';
import type { Said } from '../state/useAction';
import * as css from './reacts.css';
import { gloss } from './useReacts';

/**
 * The react control (kumbukumbu#167, seshat#161): a free-text field beside
 * the sender's own recent distinct glyphs, and, in a dyad, its vocabulary
 * as favourites. Nothing else is offered as a picker. Any glyph typed is
 * posted as typed; whether it may be is the server's to say, and its
 * refusal shows here in its own words.
 */
export function GlyphPicker({
  label,
  recents,
  favourites = [],
  busy,
  said,
  send,
  onOpen,
}: {
  /** The button's name, and the dialog's. */
  label: string;
  recents: string[];
  favourites?: { emoji: string; meaning: string }[];
  busy: boolean;
  said: Said;
  /** Posts the glyph; resolves to whether it went through. */
  send: (glyph: string) => Promise<boolean>;
  onOpen?: () => void;
}) {
  const [open, setOpen] = useState(false);
  const [typed, setTyped] = useState('');
  const pick = (glyph: string) =>
    void send(glyph).then((ok) => {
      if (!ok) return;
      setTyped('');
      setOpen(false);
    });
  return (
    <DialogTrigger
      isOpen={open}
      onOpenChange={(o) => {
        setOpen(o);
        if (o) onOpen?.();
      }}
    >
      <Button className={css.add} aria-label={label}>
        React
      </Button>
      <Popover className={css.popover} placement="top start">
        <Dialog className={css.dialog} aria-label={label}>
          {favourites.length > 0 && (
            <div className={css.group} role="group" aria-label="Favourites">
              {favourites.map((v) => (
                <button key={v.emoji} type="button" className={css.choice} disabled={busy} onClick={() => pick(v.emoji)}>
                  <span className={css.emoji}>{v.emoji}</span>
                  <span>{gloss(v.meaning)}</span>
                </button>
              ))}
            </div>
          )}
          {recents.length > 0 && (
            <div className={css.recents} role="group" aria-label="Your recent glyphs">
              {recents.map((g) => (
                <button key={g} type="button" className={css.glyph} disabled={busy} onClick={() => pick(g)} aria-label={`React ${g}`}>
                  {g}
                </button>
              ))}
            </div>
          )}
          <form
            className={css.free}
            onSubmit={(e) => {
              e.preventDefault();
              const glyph = typed.trim();
              if (glyph !== '') pick(glyph);
            }}
          >
            <input className={css.field} value={typed} onChange={(e) => setTyped(e.target.value)} placeholder="Any glyph" aria-label="Any glyph" />
            <button type="submit" className={css.add} disabled={busy || typed.trim() === ''}>
              Send
            </button>
          </form>
          {said?.refused && (
            <p role="status" className={css.refused}>
              {said.text}
            </p>
          )}
        </Dialog>
      </Popover>
    </DialogTrigger>
  );
}
