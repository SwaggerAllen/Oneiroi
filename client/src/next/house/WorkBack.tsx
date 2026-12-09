import { useLocation, useNavigate } from 'react-router';
import { useNavMemory } from '../state/nav';
import { parsePlace } from '../state/routes';
import * as css from '../settings/settings.css';
import * as w from './work.css';
import { parseWorkPath, useWorkNav, workPageName } from './workRoutes';

/** The page before this one in the browser's history, when it was a queue page: its path inside Work; else null. */
function previousWorkPath(here: string): string | null {
  const idx = (window.history.state as { idx?: unknown } | null)?.idx;
  if (typeof idx !== 'number' || idx < 1) return null;
  const before = useNavMemory.getState().entries[idx - 1];
  const place = before ? parsePlace(before) : null;
  return place && place.at === 'work' && place.path !== here ? place.path : null;
}

/**
 * The queue pages' back bar (the witness, 2026-12-08: "so that I don't
 * have to click several times after doing what I wanted to do to get
 * back to the main work screen"): it stays at the top as the page
 * scrolls, with the page you came from and Work itself, as Records'
 * back bar does (records/BackBar). The page you came
 * from is the browser's own back when it was a queue page; else
 * `onPrevious` when the screen was reached from elsewhere (Records), else
 * the page's parent. `labels` names a path better than its route does (a
 * task by its title).
 */
export function WorkBack({ parent, labels = {}, onPrevious }: { parent: string; labels?: Record<string, string>; onPrevious?: () => void }) {
  const nav = useWorkNav();
  const navigate = useNavigate();
  const { pathname } = useLocation();
  const here = parsePlace(pathname);
  const prev = previousWorkPath(here && here.at === 'work' ? here.path : '');
  const name = (path: string) => labels[path] ?? workPageName(parseWorkPath(path));
  const back =
    prev !== null
      ? { label: name(prev), go: () => void navigate(-1), root: prev === '' }
      : onPrevious
        ? { label: 'Back', go: onPrevious, root: false }
        : { label: name(parent), go: () => nav(parent), root: parent === '' };
  return (
    <nav className={w.backBar} aria-label="Back">
      <button type="button" className={css.back} onClick={back.go}>
        ‹ {back.label}
      </button>
      {!back.root && (
        <button type="button" className={w.backRoot} onClick={() => nav('')}>
          Work
        </button>
      )}
    </nav>
  );
}
