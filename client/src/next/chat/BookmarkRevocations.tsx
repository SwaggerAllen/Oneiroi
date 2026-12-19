import type { Bookmark } from '../../api/generated';

export function BookmarkRevocations({ entries }: { entries: Bookmark['citation_revocations'] }) {
  if (!entries?.length) return null;
  return (
    <ul aria-label="Revoked citations">
      {entries.map(({ ordinal, citation, at, note }) => (
        <li key={ordinal}>
          Citation {ordinal} · {citation} revoked <time dateTime={at}>{new Date(at).toLocaleDateString()}</time>. {note}
        </li>
      ))}
    </ul>
  );
}
