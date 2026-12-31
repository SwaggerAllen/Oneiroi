import { QueryClientContext } from '@tanstack/react-query';
import { useCallback, useContext, useEffect, useId, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { whyFailed } from '../../api/client';
import { useSubject } from '../state/resident';
import { buildCitation, hasControl, type CitationResult, type Parts } from './copy';
import { CopyIcon } from './icons';
import { useMe } from './serverName';
import * as css from './copy.css';

type Props = Omit<Parts, 'scope'> & { scope?: string; header?: boolean };

export function CopyCitation(props: Props) {
  const subject = useSubject();
  const queries = useContext(QueryClientContext);
  const scope = props.scope ?? subject.slug;
  if (!hasControl(scope, props.kind, props.target)) return null;
  return queries ? <AccountCopy {...props} scope={scope} /> : null;
}

function AccountCopy({ header, ...parts }: Parts & { header?: boolean }) {
  const account = useMe();
  const built =
    !parts.scope.startsWith('github/') && account.isError
      ? { error: "Couldn't read your account, so no citation can be formed — " + whyFailed(account.error) }
      : !parts.scope.startsWith('github/') && account.isPending
        ? { error: 'Reading your account…' }
        : buildCitation(parts, account.data?.server ?? null);
  return <Control key={'ok' in built ? built.ok : null} built={built} header={header} />;
}

function Control({ built, header }: { built: CitationResult; header?: boolean }) {
  const text = 'ok' in built ? built.ok : undefined;
  const reason = 'error' in built ? built.error : undefined;
  const [state, set] = useState<'idle' | 'copied' | 'refused'>('idle');
  const field = useRef<HTMLInputElement>(null);
  const button = useRef<HTMLButtonElement>(null);
  // A dialog owns its focus. Its manual-copy field must stay in that
  // focus scope, even when its trigger sits in a scrolling list.
  const [portal, setPortal] = useState<Element | null>(null);
  const attach = useCallback((node: HTMLButtonElement | null) => {
    button.current = node;
    if (node) setPortal(node.closest('[role="dialog"], dialog') ?? document.body);
  }, []);
  const id = useId();
  const timer = useRef<number | undefined>(undefined);
  useEffect(() => () => window.clearTimeout(timer.current), []);
  useEffect(() => {
    if (state !== 'refused') return;
    field.current?.focus();
    field.current?.select();
    const away = (e: Event) => {
      if (e.target !== field.current && e.target !== window && e.target !== document) set('idle');
    };
    document.addEventListener('focusin', away);
    document.addEventListener('pointerdown', away);
    return () => {
      document.removeEventListener('focusin', away);
      document.removeEventListener('pointerdown', away);
    };
  }, [state]);
  useEffect(() => {
    if (state !== 'copied') return;
    const clear = () => set('idle');
    document.addEventListener('citation-copy', clear);
    return () => document.removeEventListener('citation-copy', clear);
  }, [state]);
  async function copy() {
    if (!text) return;
    document.dispatchEvent(new Event('citation-copy'));
    window.clearTimeout(timer.current);
    try {
      await navigator.clipboard.writeText(text);
      set('copied');
      timer.current = window.setTimeout(() => set('idle'), 5000);
    } catch {
      set('refused');
      field.current?.select();
    }
  }
  return (
    <>
      <button
        type="button"
        ref={attach}
        className={header ? css.button : css.button + ' ' + css.row}
        disabled={!!reason}
        title={reason ?? 'Copy citation'}
        aria-describedby={reason ? id : undefined}
        aria-label={text ? 'Copy citation ' + text : 'Copy citation'}
        onClick={(e) => {
          e.stopPropagation();
          void copy();
        }}
      >
        <CopyIcon />
        {header && 'Copy citation'}
      </button>
      {/* Keep descriptions outside the row's text, including in lists of pins. */}
      {reason && portal && createPortal(<span id={id} hidden>{reason}</span>, portal)}
      {portal && text && state !== 'idle' &&
        createPortal(
          <div className={css.notice} aria-live="polite" onClick={(e) => e.stopPropagation()}>
            {state === 'copied' && (
              <>
                Copied{' '}
                {text.split(/(?<=[/:@])/).map((token, i) => (
                  <span key={i} style={{ whiteSpace: 'nowrap' }}>
                    {token}
                    <wbr />
                  </span>
                ))}
              </>
            )}
            {state === 'refused' && (
              <label>
                Couldn't copy — select and copy it
                <input
                  readOnly
                  ref={field}
                  value={text}
                  style={{ width: '100%' }}
                  onKeyDown={(e) => {
                    if (e.key === 'Escape' || e.key === 'Tab') {
                      e.preventDefault();
                      e.stopPropagation();
                      set('idle');
                      button.current?.focus();
                    }
                  }}
                />
              </label>
            )}
          </div>,
          portal,
        )}
    </>
  );
}
