import type { ReactNode } from 'react';
import { useShell } from '../state/store';
import { BellIcon, ChevronIcon, GearIcon, SearchIcon } from './icons';
import { presenceLine, useNow, usePresence } from './presence';
import type { RunnerChip } from './runner';
import * as css from './shell.css';

export interface HeaderProps {
  name: string;
  waiting: number;
  /** A turn failed (brain#89): the dot goes red. */
  failing?: boolean;
  onSubject?: () => void;
  onBell?: () => void;
  onSettings?: () => void;
  /** Search: a resident's life, or the house's threads, records and charter (seshat#80). */
  search?: boolean;
  /** Something unread in another workspace (gaia#58): a dot by the subject menu. */
  unreadElsewhere?: boolean;
  /**
   * A workspace of the subject's own (her succession, client#22): its name
   * in place of the presence line, and its own controls in place of
   * search, the bell and settings.
   */
  workspace?: { line: string; end: ReactNode };
  /** Her runner, when her turns run on one (brain#158): online, offline since when, what it holds. */
  runner?: RunnerChip | null;
}

export function Header({ name, waiting, failing = false, unreadElsewhere = false, onSubject, onBell, onSettings, search = true, workspace, runner }: HeaderProps) {
  const presence = usePresence();
  const connection = useShell((s) => s.connection);
  const setSearchOpen = useShell((s) => s.setSearchOpen);
  const working = presence.state !== 'idle';
  const now = useNow(working);
  const line = presenceLine(presence, connection === 'connected', now);

  return (
    <header className={css.header}>
      <button type="button" className={css.subject} onClick={onSubject} aria-label={workspace ? `${name}, ${workspace.line.toLowerCase()}: choose a subject` : `${name}, choose a subject`}>
        <span className={css.avatar} data-working={working}>
          {name.slice(0, 1)}
          <span
            className={`${css.dotBase} ${css.connectionDot[connection]}`}
            role="img"
            aria-label={connection === 'connected' ? 'Connected' : connection === 'connecting' ? 'Reconnecting' : 'Offline'}
          />
        </span>
        <span style={{ display: 'flex', flexDirection: 'column', alignItems: 'flex-start', gap: 1 }}>
          <span style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
            <span className={css.name}>{name}</span>
            <ChevronIcon />
            {unreadElsewhere && <span className={css.unreadDot} role="img" aria-label="Unread in another workspace" />}
          </span>
          {workspace ? (
            <span className={css.workspaceLine}>{workspace.line}</span>
          ) : (
            <span className={css.presence} data-working={working} aria-live="polite">
              {line}
            </span>
          )}
          {!workspace && runner && (
            <span className={css.runnerChip} data-tone={runner.tone} aria-label={runner.text}>
              <span className={css.runnerDot[runner.tone]} aria-hidden />
              {runner.text}
            </span>
          )}
        </span>
      </button>
      {workspace ? (
        <div style={{ display: 'flex', alignItems: 'center', gap: 4 }}>{workspace.end}</div>
      ) : (
      <div style={{ display: 'flex' }}>
        {search && (
          <button type="button" className={css.iconButton} aria-label="Search everything" onClick={() => setSearchOpen(true)}>
            <SearchIcon />
          </button>
        )}
        <button
          type="button"
          className={css.iconButton}
          aria-label={waiting ? `Waiting on you, ${waiting}${failing ? ', something failed' : ''}` : 'Nothing waiting on you'}
          onClick={onBell}
        >
          <BellIcon />
          {waiting > 0 && <span className={failing ? css.badgeFailing : css.badge}>{waiting}</span>}
        </button>
        <button type="button" className={css.iconButton} aria-label="Settings" onClick={onSettings}>
          <GearIcon />
        </button>
      </div>
      )}
    </header>
  );
}
