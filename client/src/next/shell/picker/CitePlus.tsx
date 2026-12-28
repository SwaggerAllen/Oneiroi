import { useEffect, useMemo, useRef, useState, type ReactNode, type RefObject } from 'react';
import { CitationPicker } from './CitationPicker';
import { insertAt, isPickerKey, mapSelection, type Snapshot } from './insert';
import { useCiteScope, type CiteScope } from './scope';
import * as css from './picker.css';

type Box = HTMLTextAreaElement | HTMLInputElement;

const snapshotOf = (el: Box): Snapshot => ({ value: el.value, start: el.selectionStart ?? el.value.length, end: el.selectionEnd ?? el.value.length });

/**
 * The "+" beside a text input (client#47): it opens the citation picker
 * over the input's workspace, and its shortcut in the input does the same.
 * On opening it records the input's value and selection; Insert calls
 * `onChange`, the input's own setter, exactly once with the previewed
 * string at the mapped selection; Cancel and Esc call nothing. Either
 * gives the input its focus and selection back once the change is
 * committed.
 */
export function CitePlus({
  target,
  value,
  onChange,
  filter = true,
  scope: given,
}: {
  target: RefObject<Box | null>;
  value: string;
  onChange: (text: string) => void;
  /** Whether the reach filter is offered (the feedback sheet's and a succession's hide it). */
  filter?: boolean;
  scope?: CiteScope;
}) {
  const fromScreen = useCiteScope();
  const scope = given ?? fromScreen;
  // Open while it holds the input as it stood on opening.
  const [opened, setOpened] = useState<{ snap: Snapshot; anchor: DOMRect } | null>(null);
  const [restore, setRestore] = useState<{ start: number; end: number } | null>(null);
  const pressed = useRef<Snapshot | null>(null);

  // The shortcut in the input, handled first and doing nothing else; nothing while an input method composes.
  useEffect(() => {
    const el = target.current;
    if (!el) return;
    let composing = false;
    const onStart = () => (composing = true);
    const onEnd = () => (composing = false);
    const onKey = (e: KeyboardEvent) => {
      if (!isPickerKey(e) || e.isComposing || composing) return;
      e.preventDefault();
      e.stopPropagation();
      setOpened({ snap: snapshotOf(el), anchor: el.getBoundingClientRect() });
    };
    el.addEventListener('compositionstart', onStart);
    el.addEventListener('compositionend', onEnd);
    el.addEventListener('keydown', onKey as EventListener, true);
    return () => {
      el.removeEventListener('compositionstart', onStart);
      el.removeEventListener('compositionend', onEnd);
      el.removeEventListener('keydown', onKey as EventListener, true);
    };
  }, [target]);

  // Focus and the selection go back once the change is committed; an input gone from the screen gets nothing.
  useEffect(() => {
    if (opened || !restore) return;
    const frame = requestAnimationFrame(() => {
      const el = target.current;
      if (el && el.isConnected) {
        el.focus();
        el.setSelectionRange(restore.start, restore.end);
      }
      setRestore(null);
    });
    return () => cancelAnimationFrame(frame);
  }, [opened, restore, target]);

  const mapped = opened ? mapSelection(opened.snap, value) : null;
  const overlap = !!mapped && 'overlap' in mapped;

  const close = (at: { start: number; end: number }) => {
    setRestore(at);
    setOpened(null);
  };

  return (
    <>
      <button
        type="button"
        className={css.plus}
        aria-label="Add a citation"
        title="Add a citation (Ctrl/Cmd-Shift-K)"
        // Recorded on the press, before the input blurs.
        onPointerDown={() => {
          pressed.current = target.current ? snapshotOf(target.current) : null;
        }}
        onClick={() => {
          const el = target.current;
          const snap = pressed.current ?? (el ? snapshotOf(el) : null);
          pressed.current = null;
          if (el && snap) setOpened({ snap, anchor: el.getBoundingClientRect() });
        }}
      >
        +
      </button>
      {opened && mapped && (
        <CitationPicker
          scope={scope}
          filter={filter}
          overlap={overlap}
          anchor={opened.anchor}
          onCancel={() => close('overlap' in mapped ? { start: mapped.caret, end: mapped.caret } : mapped)}
          onInsert={(read) => {
            if ('overlap' in mapped) return;
            const next = insertAt(value, mapped.start, mapped.end, read.citation);
            onChange(next.value);
            close({ start: next.caret, end: next.caret });
          }}
        />
      )}
    </>
  );
}

/**
 * A text area drawn by its own screen with its "+" beside it: the picker's input is the one text area inside.
 * `disabled` is the text area's own: while it holds, no "+" is shown (as the shared `TextArea`'s), since an
 * Insert would change words that can't be typed in, and an open picker closes with it.
 */
export function WithCite({ children, disabled = false, ...plus }: Omit<Parameters<typeof CitePlus>[0], 'target'> & { children: ReactNode; disabled?: boolean }) {
  const wrap = useRef<HTMLDivElement>(null);
  const target = useMemo<RefObject<HTMLTextAreaElement | null>>(
    () => ({
      get current() {
        return wrap.current?.querySelector('textarea') ?? null;
      },
    }),
    [],
  );
  return (
    <div className={css.withPlus}>
      <div ref={wrap} className={css.grow}>
        {children}
      </div>
      {!disabled && <CitePlus target={target} {...plus} />}
    </div>
  );
}
