import { ChatIcon, RecordsIcon, TimeIcon } from '../shell/icons';
import { BottomTabs } from '../shell/TabBar';
import { DeliberationTabs } from './Deliberation';
import { useLocation } from 'react-router';
import { useBarTabs } from '../state/nav';
import { useSubject } from '../state/resident';
import { successionBar, useGo, useNeeds, useSuccession, useThread, workspaceTab, type WorkspaceTab } from './hooks';
import { barActive, barStep, hasNoThread, isStep, locked, NO_THREAD, nowStep, tabOf, tabPath, threadOf, type StepTab } from './logic';

// The succession's own tab bars, in the shell's place at the bottom (the
// witness, 2026-11-28: every page with two or more tabs; Andrew,
// 2026-12-03: every succession page has Chat, Overview and Step).

/**
 * The bar for a succession page: deliberation's own four (it is timed,
 * so its bar leads nowhere else, client#24), the workspace's three, or
 * Chat, Overview and Step everywhere else.
 */
export function SuccessionTabs({ path }: { path: string }) {
  const first = path.split('/')[0];
  if (first === 'deliberation') return <DeliberationTabs path={path} />;
  if (first === 'workspace') return <WorkspaceBar path={path} />;
  return <StepBar path={path} />;
}

/**
 * Chat, Overview and Step (client#20, #24; Andrew, 2026-12-03): on every
 * succession page but deliberation's. Chat opens the step's thread
 * (deliberation's room's Thread tab, when it is the step now); on judging and the encounter it is greyed, and tapping it says
 * the server's why. Step opens the step; screening has no page, so its
 * Step is greyed. The Step tab carries a dot while something there
 * waits on you. Nothing is drawn while there is no succession.
 */
function StepBar({ path }: { path: string }) {
  const go = useGo();
  const q = useSuccession();
  const s = q.data?.succession ?? null;
  const step = barStep(path, nowStep(s));
  const needs = useNeeds(!!s).on(step ?? '');
  const thread = step ? threadOf(step) : null;
  const silent = !!thread && NO_THREAD.includes(thread);
  const none = useThread(thread ?? 'judging', silent);
  const { slug } = useSubject();
  // A step's own page is remembered under its tab; About, the Overview alone and the rest are under none.
  const select = useBarTabs<StepTab>({
    scope: successionBar(slug, `step/${step ?? ''}`),
    at: isStep(path) ? tabOf(path) : null,
    path,
    root: (t) => (step ? tabPath(step, t) : 'overview'),
    open: go,
  });
  if (!s) return null;
  const shut = locked(s) ? 'Opens once the fork is made' : 'No step is open';
  const why = hasNoThread(none.data) ? none.data.why : 'This step has no thread.';
  return (
    <BottomTabs<StepTab>
      label={isStep(path) ? 'This step' : 'The step now'}
      active={barActive(path)}
      onSelect={select}
      items={[
        { key: 'chat', label: 'Chat', icon: <ChatIcon />, off: !step ? shut : silent ? why : undefined },
        { key: 'overview', label: 'Overview', icon: <OverviewIcon /> },
        {
          key: 'step',
          label: 'Step',
          icon: <TimeIcon />,
          mark: needs ? 'Waiting on you here' : undefined,
          off: !step ? shut : step === 'screening' ? 'Screening has no page of its own: it shows on the Overview.' : undefined,
        },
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
  const { slug } = useSubject();
  const { search } = useLocation();
  const at = workspaceTab(path);
  const select = useBarTabs<WorkspaceTab>({ scope: successionBar(slug, 'workspace'), at, path: `${path}${search}`, root: (t) => (t === 'posts' ? 'workspace' : `workspace/${t}`), open: go });
  return (
    <BottomTabs
      label="Her succession's workspace"
      active={at}
      onSelect={select}
      items={[
        { key: 'posts', label: 'Posts', icon: <ChatIcon /> },
        { key: 'records', label: 'Records', icon: <RecordsIcon /> },
        { key: 'work', label: 'Work', icon: <TimeIcon /> },
      ]}
    />
  );
}
