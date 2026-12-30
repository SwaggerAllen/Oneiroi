import type { QueueTask } from '../../api/types';
import * as css from '../settings/settings.css';
import { workHref, workPath } from './workRoutes';

/**
 * A task's waits on other tasks (client#90, sunna/queue#55 to #58): the
 * server's words for what the wait is doing now, in every state of its
 * open step, each task it waits on linked, and each stuck step beside it,
 * styled apart and never merged into it. It offers no cancel: nothing was
 * cancelled. Nothing when the task waits on none. The words are the
 * server's (`blocked` on the task's read); this only draws them.
 */
export function WaitBanner({ task }: { task: QueueTask }) {
  const b = task.blocked;
  if (!b) return null;
  return (
    <div className={css.column} style={{ gap: 4 }}>
      <span role="status" aria-label={`Task #${task.number} is blocked`} data-wait-state={b.state} style={{ borderInlineStart: '4px solid #5b7fbf', padding: '6px 10px', background: '#5b7fbf1c' }}>
        {b.words}
        {b.waits.map((w) => (
          <span key={w.number}>
            {' · '}
            <a href={workHref(workPath.task(w.number))}>
              {w.spin_off ? 'its spin-off ' : ''}#{w.number} {w.title}
            </a>
          </span>
        ))}
      </span>
      {b.stuck.map((s) => (
        <span key={s.act} aria-label={`${s.act} is stuck`} style={{ borderInlineStart: '4px solid #c0392b', padding: '6px 10px', background: '#c0392b14' }}>
          {s.words}
        </span>
      ))}
    </div>
  );
}
