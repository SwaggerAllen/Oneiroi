import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api } from '../../api/client';
import type { ToolCall, ToolCallList as ToolCallListData } from '../../api/types';
import * as css from '../inbox/inbox.css';
import { chatKey } from './keys';
import * as own from './toolCall.css';
import { PANELS_STYLE } from './toolCalls';

// A turn's tool calls opened whole (screen:next-chat, "Opening a call";
// kumbukumbu#258, brain#227): the server says everything, the screen
// shows it as given, untruncated, selectable and copyable as plain text.

const NEVER_REACHED = 'Never reached the platform.';

/** A text whole in a pre, with its copy button. */
export function CopyText({ text, label }: { text: string; label: string }) {
  const [said, setSaid] = useState<string | null>(null);
  const copy = () => {
    const clip = typeof navigator !== 'undefined' ? navigator.clipboard : undefined;
    if (!clip?.writeText) {
      setSaid('Copying is not available here: select the text instead.');
      return;
    }
    clip.writeText(text).then(
      () => setSaid('Copied.'),
      () => setSaid('Could not copy: select the text instead.'),
    );
  };
  return (
    <div className={own.block}>
      <pre className={own.pre} aria-label={label}>
        {text}
      </pre>
      <span className={css.row}>
        <button type="button" className={own.copy} onClick={copy} aria-label={`Copy ${label}`}>
          Copy
        </button>
        {said && <span className={own.caption}>{said}</span>}
      </span>
    </div>
  );
}

type Side = NonNullable<ToolCall['emitted']>;

/** A platform stream's count (brain/tools#20): 0 said as 0, a count never kept said so. */
export function undecodableWords(undecodable: number | null | undefined): string {
  if (undecodable === null || undecodable === undefined) return 'Stream events that could not be decoded: not recorded';
  return `${undecodable.toLocaleString()} stream ${undecodable === 1 ? 'event' : 'events'} could not be decoded`;
}

function ArgumentPanel({ side, name, stream }: { side: Side | undefined; name: string; stream?: boolean }) {
  if (!side) return <div className={own.block} data-panel={name}><p className={css.note}>Nothing was given for this side.</p></div>;
  return (
    <div className={own.block} data-panel={name}>
      <p className={own.caption}>{side.label}</p>
      {stream && side.recorded && Array.isArray(side.pieces) && <p className={own.caption}>{undecodableWords(side.undecodable)}</p>}
      {side.recorded && side.text !== null ? (
        side.text === '' ? <p className={css.note}>Empty: no characters.</p> : <CopyText text={side.text} label={`arguments ${name}`} />
      ) : (
        <p className={css.note}>{side.why ?? 'Not recorded.'}</p>
      )}
      {side.pieces && side.pieces.length > 1 && (
        <details>
          <summary className={css.summary}>The pieces as streamed ({side.pieces.length})</summary>
          {side.pieces.map((p, i) => (
            <CopyText key={i} text={p} label={`piece ${i + 1} ${name}`} />
          ))}
        </details>
      )}
    </div>
  );
}

const pretty = (v: unknown) => JSON.stringify(v, null, 2);

/** One call whole, as the server gave it: what the panel shows. */
export function ToolCallView({ data }: { data: ToolCall }) {
  if (data.state !== 'open') {
    return (
      <p className={css.note} role="status">
        {data.message}
      </p>
    );
  }
  const head = data.head;
  const cmp = data.comparison;
  const schema = data.schema;
  const result = data.result;
  const heads = [
    `Call ${data.number} of ${data.of}`,
    data.action ? `${data.tool} · ${data.action}` : data.tool,
    `turn ${data.turn_ref}`,
    head?.round != null ? `round ${head.round}` : 'round unknown',
    head?.at ? new Date(head.at).toLocaleString() : null,
    head?.model ?? null,
    head ? `host ${head.host ?? 'not recorded'}` : null,
    head?.runtime ?? null,
  ].filter(Boolean);
  return (
    <div className={css.panel} style={{ flexBasis: '100%', minWidth: 0 }} data-call={data.number}>
      <p className={css.meta}>{heads.join(' · ')}</p>
      {data.line !== null && data.line !== undefined ? (
        <>
          <p className={css.note}>This older turn's stored line cannot be split with certainty, so it is shown whole.</p>
          <CopyText text={data.line} label="the stored line" />
        </>
      ) : (
        <>
          {cmp && <p className={css.text}>{cmp.words}</p>}
          {cmp && cmp.verdict === 'different' && (
            <ul className={own.list}>
              {cmp.added.length > 0 && <li className={css.note}>Added: {cmp.added.join(', ')}</li>}
              {cmp.missing.length > 0 && <li className={css.note}>Missing: {cmp.missing.join(', ')}</li>}
              {cmp.changed.length > 0 && <li className={css.note}>Changed: {cmp.changed.join(', ')}</li>}
            </ul>
          )}
          <div style={PANELS_STYLE} data-panels="argument">
            <ArgumentPanel side={data.emitted} name="as emitted" stream={head?.runtime === 'platform'} />
            <ArgumentPanel side={data.received} name="as received" />
          </div>
          {data.matched === false && <p className={css.note}>not matched</p>}
        </>
      )}
      {(data.unknown_keys === null || (data.unknown_keys ?? []).length > 0) && (
        <div className={own.block} data-keys={data.keys_check?.status}>
          <p className={own.caption}>Keys the schema doesn't have</p>
          {data.keys_check?.words && <p className={css.note}>{data.keys_check.words}</p>}
          <ul className={own.list}>
            {(data.unknown_keys ?? []).map((k) => (
              <li key={k.key} className={css.note}>
                <code>{k.key}</code>: {k.words}
              </li>
            ))}
          </ul>
        </div>
      )}
      {data.shown_back !== null && data.shown_back !== undefined && (
        <div className={own.block}>
          <p className={own.caption}>She was shown back</p>
          <CopyText text={data.shown_back} label="what she was shown back" />
        </div>
      )}
      {schema && (
        <div className={own.block}>
          <p className={own.caption}>{schema.heading}</p>
          {schema.words && <p className={css.note}>{schema.words}</p>}
          {schema.tool !== null && schema.tool !== undefined && <CopyText text={pretty(schema.tool)} label="the tool's schema" />}
          {schema.digest && <p className={css.meta}>digest {schema.digest}</p>}
          {schema.lists.length > 0 && (
            <details>
              <summary className={css.summary}>Whole tool list</summary>
              {schema.lists.map((l) => (
                <div key={l.digest} className={own.block}>
                  <p className={css.meta}>
                    {[l.role, l.first_round != null ? `from round ${l.first_round}` : null, `digest ${l.digest}`].filter(Boolean).join(' · ')}
                  </p>
                  <CopyText text={pretty(l.tools)} label={`tool list ${l.digest}`} />
                </div>
              ))}
            </details>
          )}
        </div>
      )}
      {(data.line === null || data.line === undefined) && result && (
        <div className={own.block}>
          <p className={own.caption}>The result, as returned to her</p>
          {result.text !== null && <CopyText text={result.text} label="the result" />}
          {result.words && <p className={css.note}>{result.words}</p>}
        </div>
      )}
      {data.reached === false && result?.words !== NEVER_REACHED && <p className={css.note}>{NEVER_REACHED}</p>}
    </div>
  );
}

/** One call, read by its number in the turn. */
export function ToolCallPanel({ residentId, turnRef, number }: { residentId: string; turnRef: string; number: number }) {
  const call = useQuery({
    queryKey: chatKey(residentId, 'tool-call', turnRef, number),
    queryFn: () => api.toolCall(residentId, turnRef, number),
    retry: false,
  });
  if (call.isPending) return <p className={css.note} role="status">Reading the call…</p>;
  if (call.isError) return <p className={css.note} role="status">{(call.error as Error).message}</p>;
  return <ToolCallView data={call.data} />;
}

const RECORD_WORDS: Partial<Record<NonNullable<ToolCallListData['record']>, string>> = {
  missing: 'The call record is missing for this turn.',
  not_kept: "This turn's calls were not kept.",
};

/** A turn's calls in order: number, tool, action and whether refused; each opens its call. */
export function ToolCallList({ residentId, turnRef, onOpen }: { residentId: string; turnRef: string; onOpen?: (number: number) => void }) {
  const list = useQuery({
    queryKey: chatKey(residentId, 'tool-calls', turnRef),
    queryFn: () => api.toolCalls(residentId, turnRef),
    retry: false,
  });
  const [opened, setOpened] = useState<number | null>(null);
  if (list.isPending) return <p className={css.note} role="status">Reading the turn's calls…</p>;
  if (list.isError) return <p className={css.note} role="status">{(list.error as Error).message}</p>;
  const data = list.data;
  if (data.state !== 'open') {
    return (
      <p className={css.note} role="status">
        {data.message}
      </p>
    );
  }
  const calls = data.calls ?? [];
  const recordWords = data.record ? RECORD_WORDS[data.record] : undefined;
  return (
    <div className={own.block} aria-label="Tool calls">
      {recordWords && <p className={css.note}>{recordWords}</p>}
      {calls.length === 0 && !recordWords && <p className={css.note}>No tool calls on this turn.</p>}
      {calls.length > 0 && (
        <ol className={own.list}>
          {calls.map((c) => (
            <li key={c.number}>
              <button
                type="button"
                className={css.link}
                style={{ background: 'none', border: 'none', padding: 0, cursor: 'pointer', textAlign: 'left' }}
                aria-expanded={!onOpen ? opened === c.number : undefined}
                onClick={() => (onOpen ? onOpen(c.number) : setOpened(opened === c.number ? null : c.number))}
              >
                {[String(c.number), c.tool, c.action, c.refused ? 'refused' : null].filter(Boolean).join(' · ')}
              </button>
              {!onOpen && opened === c.number && <ToolCallPanel residentId={residentId} turnRef={turnRef} number={c.number} />}
            </li>
          ))}
        </ol>
      )}
    </div>
  );
}

/** A tool line in the chat, as a button opening its call below it. */
export function ToolLine({ residentId, turnRef, number, line, title, className }: { residentId: string; turnRef: string; number: number; line: string; title: string; className: string }) {
  const [open, setOpen] = useState(false);
  return (
    <>
      <button type="button" className={`${className} ${own.line}`} title={title} aria-expanded={open} data-call={number} onClick={() => setOpen(!open)}>
        ↳ {line}
      </button>
      {open && (
        <div style={{ alignSelf: 'stretch', minWidth: 0 }}>
          <ToolCallPanel residentId={residentId} turnRef={turnRef} number={number} />
        </div>
      )}
    </>
  );
}
