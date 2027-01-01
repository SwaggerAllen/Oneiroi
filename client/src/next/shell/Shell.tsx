import type { ReactNode } from 'react';
import { useState } from 'react';
import { SettingsPage } from '../settings/SettingsPage';
import { isTabPlace, TABS, type SettingsSection, type Tab } from '../state/routes';
import { useShell } from '../state/store';
import { stackOf, topOf, useLastTab, useNav, useNavMemory, usePlace, useStack } from '../state/nav';
import { subjectBase, useSubject } from '../state/resident';
import { elsewhere, useUnread } from './unread';
import { CopyAnnouncements } from './CopyCitation';
import { Header } from './Header';
import { usePushSlide, useTabDissolve } from './motion';
import { OfflineBar } from './OfflineBar';
import { UpdateBar } from './UpdateBar';
import { Overlays } from './Overlays';
import { HouseSearchSheet } from './HouseSearchSheet';
import { SearchSheet } from './SearchSheet';
import * as css from './shell.css';
import { TabBar } from './TabBar';
import { SuccessionTabs } from '../succession/Tabs';
import { SuccessionHeaderEnd } from '../succession/Menu';
import { useWide } from './useWide';
import { WorkTabs } from '../house/WorkTabs';
import { runnerChip, useRuntime } from './runner';

export interface ShellProps {
  residentId: string;
  residentName: string;
  waiting: number;
  failing?: boolean;
  onReconnect: () => void;
  /** Renders a tab at its place; every tab stays mounted. None for Work, whose tabs are its pages (client#33). */
  renderTab?: (tab: Tab, path: string) => ReactNode;
  /** The house's shell (screen:next-house): its own tab names, its own search (seshat#80). */
  house?: boolean;
}

/** The page over the tabs the address opens, and where in it: a settings page, Work or her succession. */
function pageOf(place: ReturnType<typeof usePlace>): { page: SettingsSection | null; pagePath: string } {
  if (place?.at === 'settings') return { page: place.section, pagePath: place.path };
  if (place?.at === 'work') return { page: 'queue', pagePath: place.path };
  if (place?.at === 'succession') return { page: 'succession', pagePath: place.path };
  return { page: null, pagePath: '' };
}

/**
 * The shell over a workspace (client#30): everything it shows comes from
 * the address. The tab open is the address's, or under a page the tab the
 * workspace was last on; each other tab shows where it was left.
 */
export function Shell(props: ShellProps) {
  return <CopyAnnouncements><Workspace {...props} /></CopyAnnouncements>;
}

function Workspace({ residentId, residentName, waiting, failing = false, onReconnect, renderTab, house = false }: ShellProps) {
  const unread = useUnread().counts;
  const subject = useSubject();
  const base = subjectBase(subject);
  const place = usePlace();
  const nav = useNav();
  const lastTab = useLastTab(base);
  const tab: Tab = isTabPlace(place) ? place.tab : lastTab;
  // Each tab's place: the address's for the tab open, the stack's top for the rest.
  const stacks = useNavMemory((m) => m.stacks);
  const pathOf = (t: Tab) => (isTabPlace(place) && place.tab === t ? place.path : base ? topOf(stackOf({ stacks }, base, t)) : '');
  const depth = useStack(base, tab).length;
  const setOverlay = useShell((s) => s.setOverlay);
  const { page, pagePath } = pageOf(place);
  const { leaving, ref } = useTabDissolve(tab);
  // The house queue is a subject of its own (the witness, 2026-11-23): its
  // name in the header, and its own four tabs under it (client#33).
  const work = page === 'queue';
  const wide = useWide();
  // On a wide screen Records and Time show the list beside the page, so
  // a push changes one pane, not the view: only the narrow layout slides.
  const [active, setActive] = useState<HTMLElement | null>(null);
  usePushSlide(active, depth, !wide);
  // Her runner, when her turns run on one (brain#158): never the house's.
  const runtime = useRuntime(house || work ? null : residentId);

  return (
    <div className={css.root}>
      <Header
        name={work ? 'Work' : residentName}
        waiting={waiting}
        failing={failing}
        unreadElsewhere={elsewhere(unread, residentId)}
        onSubject={() => setOverlay('subject')}
        onBell={() => setOverlay('bell')}
        onSettings={() => setOverlay('settings')}
        runner={work ? null : runnerChip(runtime.data)}
        // Her succession is a workspace of hers (client#22): its own line and its own menu.
        workspace={page === 'succession' ? { line: 'Succession', end: <SuccessionHeaderEnd /> } : undefined}
      />
      <div className={css.bar}>
        <OfflineBar onReconnect={onReconnect} />
        <UpdateBar />
      </div>
      <main className={css.main}>
        {renderTab && TABS.map((t) => (
          <section
            key={t}
            ref={(el) => {
              ref(t)(el);
              if (t === tab && el !== active) setActive(el);
            }}
            className={css.panel}
            hidden={page !== null || (t !== tab && t !== leaving)}
            data-leaving={t === leaving || undefined}
            aria-label={t}
            inert={page !== null || t !== tab}
          >
            {renderTab(t, pathOf(t))}
          </section>
        ))}
        {page && (
          <section className={css.panel} aria-label="settings">
            <SettingsPage section={page} onBack={() => nav.setPage(null)} />
          </section>
        )}
      </main>
      {/* Her succession puts its own tabs in the bar's place on every page of it: Chat, Overview and Step (client#24), the workspace its three (screen:next-succession). */}
      {/* Work's own bar (client#33): Backlog, Chat, Questions and Records, on every Work page, the task's, an activity's and a document's too. */}
      {work ? <WorkTabs path={pagePath} /> : page === 'succession' ? <SuccessionTabs path={pagePath} /> : <TabBar active={tab} onSelect={nav.setTab} house={house} />}
      {house || work ? <HouseSearchSheet /> : <SearchSheet residentId={residentId} residentName={residentName} />}
      <Overlays />
    </div>
  );
}
