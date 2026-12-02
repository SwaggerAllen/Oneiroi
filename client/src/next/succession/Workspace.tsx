import { HouseRecords } from '../house/HouseRecords';
import { HouseWork } from '../house/Work';
import type { Space } from '../house/space';
import { Threads } from '../house/Threads';
import * as settingsCss from '../settings/settings.css';
import { useSubject } from '../state/resident';
import { useGo, useWorkspace, workspaceTab } from './hooks';

/**
 * Her succession's own workspace (screen:next-succession; janus#102,
 * #103, seshat#118): the house's Chat and Records mounted over its own
 * repository, by a space, so C0's copies, its documents and its posts
 * read there as the house's do there. Pushed on `workspace:<id>`. The
 * room, the packet and blind judging keep their own screens, and the step
 * threads theirs. Its Work tab is the house's Work over the workspace's
 * own queue (sunna#135): its tasks, reviews and pins, its roster's.
 */
export function WorkspacePage({ path, back }: { path: string; back: () => void }) {
  const { id } = useSubject();
  const go = useGo();
  const ws = useWorkspace();
  const workspaceId = ws.data?.workspace_id ?? null;
  if (ws.isPending) return <p className={settingsCss.note}>Reading…</p>;
  if (!workspaceId) return <p className={settingsCss.note}>Her succession has no workspace open: it opens at her yes, and a dry run's is removed at its end.</p>;
  const space: Space = { kind: 'succession', residentId: id, workspaceId };
  if (workspaceTab(path) === 'work') {
    // Its own queue (sunna#135): the house's Work over the workspace's key.
    const rest = path.split('/').slice(2).join('/');
    return <HouseWork space={space} path={rest} nav={(p) => go(p ? `workspace/work/${p}` : 'workspace/work')} />;
  }
  if (workspaceTab(path) === 'records') {
    const rest = path.split('/').slice(2).join('/');
    return (
      <HouseRecords
        path={rest}
        space={space}
        nav={{ push: (p) => go(`workspace/records/${p}`), back: () => (rest === '' ? back() : go('workspace/records')) }}
      />
    );
  }
  return <Threads space={space} />;
}
