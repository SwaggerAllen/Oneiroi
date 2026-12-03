import type { ReactNode } from 'react';
import type { Readers, Succession } from '../../api/types';
import * as settingsCss from '../settings/settings.css';
import * as css from './succession.css';
import { useShell } from '../state/store';
import { useGo } from './hooks';
import { backOf, nextOf, walkLabel } from './logic';

export function Chip({ kind, children }: { kind: keyof typeof css.chip; children: ReactNode }) {
  return <span className={css.chip[kind]}>{children}</span>;
}

/** A rule the page holds to, said once: the mocks' amber wall. */
export function Wall({ children }: { children: ReactNode }) {
  return (
    <p className={css.wall} role="note">
      {children}
    </p>
  );
}

/** The dry run's mark: on every page while the succession is a rehearsal. */
export function DryMark({ s }: { s: Succession | null | undefined }) {
  if (!s?.dry_run) return null;
  return (
    <span className={css.dry} title="A dry run: everything is real but the replacement, which is rehearsed on a copy and never touches her">
      Dry run
    </span>
  );
}

/** The evaluation framework a screening recorded at its start (janus#66); nothing before. */
export function ProtocolLine({ s }: { s: Succession | null | undefined }) {
  if (!s?.framework_version) return null;
  return <p className={css.protocol}>Screening under {s.framework_version}</p>;
}

/**
 * The bar under the header (client#19): Back to the page before in the
 * walk, where this page is, and Next to the page after, greyed with
 * what it waits on while that step is not reached. Fixed: the page
 * scrolls under it. No Succession home: the Overview is a tab of every
 * step.
 */
export function PageNav({ s }: { s: Succession | null | undefined }) {
  const go = useGo();
  const path = useShell((x) => x.pagePath);
  const back = backOf(path, s);
  const next = nextOf(path, s);
  return (
    <nav className={css.nav} aria-label="Succession pages">
      {back ? (
        <button type="button" className={css.navLink} onClick={() => go(back.page)}>
          ‹ {back.name}
        </button>
      ) : (
        // About is the start: the way out is the header's subject menu, back to her chat.
        <span />
      )}
      <span className={css.navMid}>{walkLabel(path, s)}</span>
      {next ? (
        next.open ? (
          <button type="button" className={css.navNext} onClick={() => go(next.page)} aria-label={`Next: ${next.name}`}>
            {next.name} ›
          </button>
        ) : (
          <button type="button" className={css.navOff} aria-disabled="true" title={next.waits} aria-label={`Next: ${next.name}. ${next.waits ?? ''}`}>
            {next.name} ›
          </button>
        )
      ) : (
        <span />
      )}
    </nav>
  );
}

/**
 * A succession page's head (client#20): the step it belongs to over the
 * title when that says more, the title, then "About this page" or "About
 * this step", a paragraph or two in plain words. Anything else said once
 * on the page goes in that paragraph or an accordion.
 */
export function PageHead({ title, kicker, about, step = true }: { title: string; kicker?: string; about?: ReactNode; step?: boolean }) {
  return (
    <>
      <div className={css.headStack}>
        {kicker && <span className={css.kicker}>{kicker}</span>}
        <h1 className={css.title}>{title}</h1>
      </div>
      {about && (
        <section className={css.about} aria-label={step ? 'About this step' : 'About this page'}>
          <h2 className={css.aboutHead}>{step ? 'About this step' : 'About this page'}</h2>
          {typeof about === 'string' ? <p className={css.aboutText}>{about}</p> : about}
        </section>
      )}
    </>
  );
}

/** A paragraph of an About section. */
export function AboutText({ children }: { children: ReactNode }) {
  return <p className={css.aboutText}>{children}</p>;
}

/**
 * The step's interaction surface (client#20): what you can do here, at
 * the top of the page in the witness's bordered card, with its state in
 * a chip.
 */
export function Surface({ title, chip, label, children }: { title: ReactNode; chip?: ReactNode; label?: string; children?: ReactNode }) {
  return (
    <section className={settingsCss.cardWitness} aria-label={label ?? (typeof title === 'string' ? title : undefined)}>
      <div className={css.surfaceHead}>
        <strong style={{ flex: 1, minWidth: 0 }}>{title}</strong>
        {chip}
      </div>
      {children}
    </section>
  );
}

/**
 * A section folded (client#20): its title and pills in view, its body a
 * tap away. `needs` puts the amber "Needs you" pill on it; `count` a
 * quiet count; `chip` any other state.
 */
export function Fold({ title, count, needs, chip, open, label, children }: { title: string; count?: ReactNode; needs?: number | boolean; chip?: ReactNode; open?: boolean; label?: string; children: ReactNode }) {
  return (
    <details className={css.acc} open={open} aria-label={label ?? title}>
      <summary className={css.accSummary}>
        <span>{title}</span>
        {count !== undefined && count !== null && <Chip kind="muted">{count}</Chip>}
        {chip}
        {needs ? <Chip kind="wait">{typeof needs === 'number' && needs > 1 ? `Needs you · ${needs}` : 'Needs you'}</Chip> : null}
        <svg className={css.accChev} width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden>
          <path d="M9 6l6 6-6 6" />
        </svg>
      </summary>
      <div className={css.accIn}>{children}</div>
    </details>
  );
}

/**
 * Who reads this (janus#120): the server's line, from the rule the read
 * itself is checked by, never a list kept here.
 */
export function WhoReads({ readers }: { readers: Readers | null | undefined }) {
  if (!readers) return null;
  return <p className={settingsCss.note} aria-label="Who reads this">{`Who reads this: ${readers.who}`}</p>;
}

export function Row({ left, right }: { left: ReactNode; right?: ReactNode }) {
  return (
    <div className={css.row}>
      <span style={{ minWidth: 0 }}>{left}</span>
      {right}
    </div>
  );
}
