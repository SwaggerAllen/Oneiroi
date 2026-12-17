import type { Bookmark } from '../../api/generated';

export function BookmarkRevocations({ entries }: { entries: Bookmark['citation_revocations'] }) {
  if (!entries?.length) return null;
  return (
    <ul aria-label="Revoked citations">
      {entries.map(({ citation, at, note }) => (
        <li key={citation}>
          {citation} revoked <time dateTime={at}>{new Date(at).toLocaleDateString()}</time>. {note}
        </li>
      ))}
    </ul>
  );
}
