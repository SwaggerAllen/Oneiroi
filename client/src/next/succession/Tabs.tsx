import { ChatIcon, RecordsIcon, TimeIcon } from '../shell/icons';
import { BottomTabs } from '../shell/TabBar';
import { DeliberationTabs } from './Deliberation';
import { useGo, useNeeds, workspaceTab } from './hooks';
import { stepOf, tabOf, tabPath, type StepTab } from './logic';

// The succession's own tab bars, in the shell's place at the bottom (the
// witness, 2026-11-28: every page with two or more tabs). `tabbed` in
// hooks says which paths have one.

/** The bar for a tabbed succession page: deliberation's four, the workspace's three, or a step's Chat, Overview and Step. */
export function SuccessionTabs({ path }: { path: string }) {
  const first = path.split('/')[0];
  if (first === 'deliberation') return <DeliberationTabs path={path} />;
  if (first === 'workspace') return <WorkspaceBar path={path} />;
  return <StepBar path={path} />;
}

/**
 * A step's three tabs (client#20; Andrew's brief, 2026-12-02): Chat, the
 * step's thread; Overview, where the whole succession stands; Step, the
 * step's own page. The Step tab carries a dot when something there
 * waits on you.
 */
function StepBar({ path }: { path: string }) {
  const go = useGo();
  const step = stepOf(path);
  const needs = useNeeds().on(step);
  return (
    <BottomTabs<StepTab>
      label="This step"
      active={tabOf(path)}
      onSelect={(t) => go(tabPath(step, t))}
      items={[
        { key: 'chat', label: 'Chat', icon: <ChatIcon /> },
        { key: 'overview', label: 'Overview', icon: <OverviewIcon /> },
        { key: 'step', label: 'Step', icon: <TimeIcon />, mark: needs ? 'Waiting on you here' : undefined },
      ]}
    />
  );
}

const OverviewIcon = () => (
  <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" aria-hidden>
    <path d="M4 6h16M4 12h16M4 18h10" />
  </svg>
);

/** Her workspace's tabs (janus#102, sunna#135): its posts, its records and its own queue's work. */
function WorkspaceBar({ path }: { path: string }) {
  const go = useGo();
  return (
    <BottomTabs
      label="Her succession's workspace"
      active={workspaceTab(path)}
      onSelect={(t) => go(t === 'posts' ? 'workspace' : `workspace/${t}`)}
      items={[
        { key: 'posts', label: 'Posts', icon: <ChatIcon /> },
        { key: 'records', label: 'Records', icon: <RecordsIcon /> },
        { key: 'work', label: 'Work', icon: <TimeIcon /> },
      ]}
    />
  );
}
