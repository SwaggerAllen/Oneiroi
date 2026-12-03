import { useQuery } from '@tanstack/react-query';
import { api } from '../../api/client';
import * as overlayCss from '../shell/overlays.css';
import { PUSHED_FALLBACK_MS } from '../live/notices';
import { useShell } from '../state/store';
import { switchSubject, useSubjectChoice } from '../state/subject';
import { Chip } from './common';
import { bellKey, successionKey } from './hooks';
import { isSuccessionNeed, overviewPath } from './logic';
import * as css from './succession.css';

/**
 * Her succession as a workspace of its own in the Subjects sheet,
 * indented under her row (client#21; Andrew's brief, 2026-12-02): listed
 * while one is underway or has an outcome to read, with where it stands
 * and a "Needs you" pill when any of it waits on you. Choosing it lands
 * on the Overview tab of the step now (client#24); choosing her goes back
 * to her chat.
 */
export function SuccessionRow({ residentId, shown }: { residentId: string; shown: boolean }) {
  const page = useShell((x) => x.page);
  const setPage = useShell((x) => x.setPage);
  const setOverlay = useShell((x) => x.setOverlay);
  const resetStacks = useShell((x) => x.resetStacks);
  const choose = useSubjectChoice((x) => x.choose);
  const q = useQuery({ queryKey: successionKey(residentId), queryFn: () => api.succession(residentId), refetchInterval: PUSHED_FALLBACK_MS, retry: false });
  const s = q.data?.succession;
  const bell = useQuery({ queryKey: bellKey(residentId), queryFn: () => api.needsYou(residentId), enabled: !!s, retry: false });
  if (!s) return null;
  const needs = (bell.data ?? []).filter(isSuccessionNeed).length;
  const now = s.progress.steps.find((x) => x.kind === 'now');
  const meta = now ? `Step ${now.n} · ${now.name}` : s.progress.words;
  const here = shown && page === 'succession';
  const open = () => {
    setOverlay(null);
    // Lands on the Overview tab of the step now (client#24).
    if (shown) return setPage('succession', overviewPath(s));
    switchSubject(() => {
      resetStacks();
      choose(residentId);
      setPage('succession', overviewPath(s));
    });
  };
  return (
    <button type="button" className={overlayCss.row} aria-current={here ? 'true' : undefined} onClick={open} aria-label={`Succession: ${meta}${needs ? `, needs you, ${needs}` : ''}`}>
      <span className={css.subjectRow} style={{ flex: 1 }}>
        <svg width="20" height="28" viewBox="0 0 20 28" fill="none" stroke="currentColor" strokeWidth="1.5" aria-hidden style={{ flex: 'none', opacity: 0.4 }}>
          <path d="M4 0v14h14" />
        </svg>
        <span className={css.subjectLines}>
          <span>Succession</span>
          <span className={css.subjectMeta}>{meta}</span>
        </span>
      </span>
      {needs > 0 && <Chip kind="wait">{`Needs you · ${needs}`}</Chip>}
    </button>
  );
}
