import { useQuery } from '@tanstack/react-query';
import type { ReactNode } from 'react';
import { useLocation } from 'react-router';
import { api } from '../../api/client';
import { BottomTabs } from '../shell/TabBar';
import { BacklogIcon, ChatIcon, QuestionIcon, RecordsIcon } from '../shell/icons';
import { unreadKey } from '../state/keys';
import { useBarTabs } from '../state/nav';
import { useWorkNav, WORK_BAR, workTabOf, workTabRoot, type WorkTab } from './workRoutes';

const ITEMS: { key: WorkTab; label: string; icon: ReactNode }[] = [
  { key: 'backlog', label: 'Backlog', icon: <BacklogIcon /> },
  { key: 'chat', label: 'Chat', icon: <ChatIcon /> },
  { key: 'questions', label: 'Questions', icon: <QuestionIcon /> },
  { key: 'records', label: 'Records', icon: <RecordsIcon /> },
];

/**
 * Work's bottom bar (client#33): Backlog, Chat, Questions and Records,
 * the skeleton of every Work page, the task's, an activity's and a
 * document's included. Its tabs keep their places as every bottom bar's
 * do (`useBarTabs`; the witness, 2026-12-11): a tab tapped opens where it
 * was left, its filters and its scroll with it (a task or an activity
 * under Backlog), and the tab you are on, tapped again, its root. Chat
 * carries a mark while a task's thread holds something unread for you.
 */
export function WorkTabs({ path }: { path: string }) {
  const nav = useWorkNav();
  const { search } = useLocation();
  const at = workTabOf(path);
  const select = useBarTabs<WorkTab>({ scope: WORK_BAR, at, path: `${path}${search}`, root: workTabRoot, open: nav });
  const unread = useQuery({ queryKey: unreadKey(), queryFn: api.unread }).data?.work?.count ?? 0;
  return (
    <BottomTabs
      label="Work"
      items={ITEMS.map((i) => (i.key === 'chat' && unread > 0 ? { ...i, mark: `${unread} unread` } : i))}
      active={at}
      onSelect={select}
    />
  );
}
