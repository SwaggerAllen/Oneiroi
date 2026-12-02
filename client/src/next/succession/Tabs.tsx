import type { ThreadStep } from '../../api/types';
import { ChatIcon, RecordsIcon, TimeIcon } from '../shell/icons';
import { BottomTabs } from '../shell/TabBar';
import { DeliberationTabs } from './Deliberation';
import { stepTab, useGo, useThread, workspaceTab } from './hooks';

// The succession's own tab bars, in the shell's place at the bottom (the
// witness, 2026-11-28: every page with two or more tabs, the way
// deliberation does). `tabbed` in hooks says which paths have one.

const OWN: Record<ThreadStep, string> = { pool: 'The pool', questions: 'The set', c0: 'C0' };

/** The bar for a tabbed succession page: deliberation's four, or a step's own page and its thread. */
export function SuccessionTabs({ path }: { path: string }) {
  const first = path.split('/')[0];
  if (first === 'deliberation') return <DeliberationTabs path={path} />;
  if (first === 'workspace') return <WorkspaceBar path={path} />;
  return <StepBar step={first as ThreadStep} path={path} />;
}

function StepBar({ step, path }: { step: ThreadStep; path: string }) {
  const go = useGo();
  const n = useThread(step).data?.length ?? 0;
  return (
    <BottomTabs
      label={`${OWN[step]} and its thread`}
      active={stepTab(path)}
      onSelect={(t) => go(t === 'thread' ? `${step}/thread` : step)}
      items={[
        { key: 'own', label: OWN[step], icon: <RecordsIcon /> },
        { key: 'thread', label: n ? `Thread · ${n}` : 'Thread', icon: <ChatIcon /> },
      ]}
    />
  );
}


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
