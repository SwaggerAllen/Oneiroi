import * as overlayCss from '../shell/overlays.css';
import { useShell } from '../state/store';
import { useSubject } from '../state/resident';
import { DryMark } from './common';
import { useGo, useLog, useSuccession } from './hooks';
import { underway } from './logic';
import * as css from './succession.css';

/**
 * The header's end while her succession is open (client#22): the dry
 * run's mark, then ⋯, which opens the succession's menu. Search, the bell
 * and settings give way to it, as the mocks draw it; the subject menu,
 * at the left, is the way back to her chat.
 */
export function SuccessionHeaderEnd() {
  const s = useSuccession().data?.succession;
  const setOverlay = useShell((x) => x.setOverlay);
  return (
    <>
      <DryMark s={s} />
      <button type="button" className={css.menuButton} aria-label="Succession menu" onClick={() => setOverlay('succession')}>
        <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden>
          <circle cx="5" cy="12" r="1" />
          <circle cx="12" cy="12" r="1" />
          <circle cx="19" cy="12" r="1" />
        </svg>
      </button>
    </>
  );
}

/**
 * The succession's menu (client#22; the Settings board): its two pages
 * before the steps, and its records, the disclosure log and her side,
 * which nobody found at the foot of the old overview. Once it has an
 * outcome, the way to clear it.
 */
export function SuccessionMenu() {
  const { name } = useSubject();
  const go = useGo();
  const setOverlay = useShell((x) => x.setOverlay);
  const s = useSuccession().data?.succession;
  const log = useLog(!!s);
  const open = (path: string) => () => {
    setOverlay(null);
    go(path);
  };
  const entries = log.data?.length;
  return (
    <div className={overlayCss.stack}>
      <nav className={overlayCss.group} aria-label="Pages">
        <Item label="About succession" onClick={open('')} />
        <Item label="Configuration" onClick={open('config')} />
      </nav>
      <nav className={overlayCss.group} aria-label="Records">
        <Item label="Disclosure log" meta={`Everything shown to anyone, and when${entries !== undefined ? ` · ${entries} ${entries === 1 ? 'entry' : 'entries'}` : ''}`} onClick={open('log')} />
        <Item label="Her side" meta={`The tools ${name} uses in each step`} onClick={open('hers')} />
      </nav>
      {s && !underway(s) ? (
        <nav className={overlayCss.group} aria-label="Its end">
          <Item label="Clear this succession…" meta="On the Outcome page, with why, asked twice" onClick={open('outcome')} />
        </nav>
      ) : (
        <p className={overlayCss.note}>“Clear this succession” appears here once there is an outcome. Before then there is nothing to clear.</p>
      )}
    </div>
  );
}

function Item({ label, meta, onClick }: { label: string; meta?: string; onClick: () => void }) {
  return (
    <button type="button" className={overlayCss.row} onClick={onClick}>
      <span className={css.subjectLines}>
        <span>{label}</span>
        {meta && <span className={css.subjectMeta}>{meta}</span>}
      </span>
      <span className={overlayCss.since}>›</span>
    </button>
  );
}
