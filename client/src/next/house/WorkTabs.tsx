import { useQuery } from '@tanstack/react-query';
import type { ReactNode } from 'react';
import { api } from '../../api/client';
import { BottomTabs } from '../shell/TabBar';
import { BacklogIcon, ChatIcon, QuestionIcon, RecordsIcon } from '../shell/icons';
import { unreadKey } from '../state/keys';
import { useWorkNav, workTabOf, type WorkTab } from './workRoutes';

const ITEMS: { key: WorkTab; label: string; icon: ReactNode }[] = [
  { key: 'backlog', label: 'Backlog', icon: <BacklogIcon /> },
  { key: 'chat', label: 'Chat', icon: <ChatIcon /> },
  { key: 'questions', label: 'Questions', icon: <QuestionIcon /> },
  { key: 'records', label: 'Records', icon: <RecordsIcon /> },
];

/**
 * Work's bottom bar (client#33): Backlog, Chat, Questions and Records,
 * the skeleton of every Work page, the task's, an activity's and a
 * document's included; a tab opens its own root. Chat carries a mark
 * while a task's thread holds something unread for you.
 */
export function WorkTabs({ path }: { path: string }) {
  const nav = useWorkNav();
  const unread = useQuery({ queryKey: unreadKey(), queryFn: api.unread }).data?.work?.count ?? 0;
  return (
    <BottomTabs
      label="Work"
      items={ITEMS.map((i) => (i.key === 'chat' && unread > 0 ? { ...i, mark: `${unread} unread` } : i))}
      active={workTabOf(path)}
      onSelect={(tab) => nav(tab === 'backlog' ? '' : tab)}
    />
  );
}
