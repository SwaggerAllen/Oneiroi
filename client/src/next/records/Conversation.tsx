import { memo, type ReactNode } from 'react';
import { Markdown } from '../chat/Markdown';
import type { Citation } from '../chat/cite';
import * as css from './records.css';

const separator = '\n---\n\n';
const prefix = '<!-- oneiroi:message';
const time = /^(\d{4}-\d\d-\d\d)T([01]\d|2[0-3]):[0-5]\d:[0-5]\d[+-]([01]\d|2[0-3]):[0-5]\d$/;

function stored(value: unknown): value is string {
  if (typeof value !== 'string' || !time.test(value) || value.endsWith('-00:00')) return false;
  const day = new Date(value.slice(0, 10));
  return Number.isFinite(day.valueOf()) && day.toISOString().slice(0, 10) === value.slice(0, 10);
}

function bodyLength(line: string): number | null {
  if (!line.startsWith(prefix + ' ') || !line.endsWith(' -->')) return null;
  try {
    const marker = JSON.parse(line.slice(prefix.length, -4));
    if (Object.keys(marker).join(',') !== 'v,id,from,written,added,bytes' || marker.v !== 1) return null;
    if (typeof marker.id !== 'string' || !/^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(marker.id)) return null;
    if (typeof marker.from !== 'string' || !marker.from.trim() || /[\r\n]/.test(marker.from)) return null;
    if (!stored(marker.written) || !stored(marker.added) || !marker.added.endsWith('+00:00')) return null;
    return Number.isSafeInteger(marker.bytes) && marker.bytes >= 0 ? marker.bytes : null;
  } catch {
    return null;
  }
}

// seshat/library#26 counts bytes. Jump straight over each body, even when
// its text contains a second perfectly formed separator and marker.
function parts(text: string) {
  const bytes = new TextEncoder().encode(text);
  const decoder = new TextDecoder('utf-8', { ignoreBOM: true });
  const read = (start: number, end?: number) => decoder.decode(bytes.subarray(start, end));
  const boundary = (start: number) => read(start, start + separator.length) === separator;
  const result: Array<{ markdown: string; added?: string; literal?: string }> = [];
  let start = 0;
  for (let at = bytes.indexOf(10); at >= 0; at = bytes.indexOf(10, at + 1)) {
    if (!boundary(at)) continue;
    const marker = at + separator.length;
    if (read(marker, marker + prefix.length) !== prefix) continue;
    const newline = bytes.indexOf(10, marker);
    const length = newline < 0 ? null : bodyLength(read(marker, newline));
    const end = newline + 1 + (length ?? 0);
    if (length === null || end > bytes.length || (!boundary(end) && /[^ \t\r\n]/.test(read(end)))) {
      result.push({ markdown: read(start, at), literal: read(at) });
      return result;
    }
    const body = read(newline + 1, end);
    const footer = /\n<sub>(added \d{4}-\d\d-\d\d \d\d:\d\d UTC by [^\n]+)<\/sub>\n$/.exec(body);
    result.push({ markdown: read(start, marker) + body.slice(0, footer?.index), added: footer?.[1] });
    start = end;
    at = end - 1;
  }
  if (start < bytes.length) result.push({ markdown: read(start) });
  return result;
}

/** client#191. Only the recognized marker and final added line get special treatment. */
export const Conversation = memo(function Conversation({ text, onCite }: { text: string; onCite: (c: Citation) => void }) {
  const nodes: ReactNode[] = [];
  for (const { markdown, added, literal } of parts(text)) {
    if (markdown.trim()) nodes.push(<Markdown key={nodes.length} text={markdown} onCite={onCite} breaks />);
    if (added) nodes.push(<small key={nodes.length} className={css.note}>{added}</small>);
    if (literal) nodes.push(<div key={nodes.length} style={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}>{literal}</div>);
  }
  return <>{nodes}</>;
});
