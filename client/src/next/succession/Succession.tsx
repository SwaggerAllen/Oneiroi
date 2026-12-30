import { useEffect, type ReactNode } from 'react';
import type { Preparation, Succession } from '../../api/types';
import { ScrollArea } from '../shell/ScrollArea';
import * as settingsCss from '../settings/settings.css';
import { usePagePath } from '../state/nav';
import { About, Configuration } from './About';
import { PageNav } from './common';
import { Deliberation } from './Deliberation';
import { JudgeUnit, ModelRuns, Ready, Results } from './Judging';
import { Encounter, Evidence, Farewell, Hers, Log, Outcome } from './Later';
import { isStep, locked, NOW, overviewPath, stepName, stepOf, tabOf } from './logic';
import { C0, Judges, Pool, Questions } from './Preparation';
import { Overview } from './Steps';
import { StepChat } from './Thread';
import { successionKeep, useGo, useSuccession } from './hooks';
import { useSubject } from '../state/resident';
import { WorkspacePage } from './Workspace';
import { CiteScopeContext } from '../shell/picker/scope';
import * as css from './succession.css';

/** The pages open before the fork, and with no succession at all: the steps run on the fork. */
const BEFORE_THE_FORK = ['', 'config', 'overview', 'log', 'hers'];

/**
 * Her succession (screen:next-succession), a workspace of hers at
 * `#/r/<slug>/succession/<page>` (client#30), reached from the Subjects sheet under
 * her row (client#21), which lands on the Overview tab of the step now
 * (client#24). About, then Configuration, then a page a step, each with
 * its Chat, Overview and Step tabs (client#20), which every page here
 * carries (client#24); Back and Next fixed under the header walk them
 * (client#19). It tracks the
 * succession's state and acts only on the witness's own parts; she acts
 * through her tools. Leaving it for the app is the pause: there is no
 * pause control here.
 */
export function SuccessionPage() {
  // Its inputs' picker searches the house, shows no filter and says so (client#50).
  return (
    <CiteScopeContext.Provider value={SUCCESSION_SCOPE}>
      <SuccessionBody />
    </CiteScopeContext.Provider>
  );
}

const SUCCESSION_SCOPE = { kind: 'succession' } as const;

function SuccessionBody() {
  const path = usePagePath();
  const { slug } = useSubject();
  const go = useGo();
  const q = useSuccession();
  const s = q.data?.succession ?? null;
  const p = q.data?.preparation;
  const [page] = path.split('/');
  // Shut until the fork is recorded, and with none underway: a step's
  // page reached by link or hash goes to About.
  const shut = !q.isPending && !BEFORE_THE_FORK.includes(page) && page !== 'workspace' && page !== NOW && (!s || locked(s));
  useEffect(() => {
    if (shut) go('', { replace: true });
  }, [shut, go]);
  // `now` lands on the Overview tab of the step now (client#24): the bell's way in.
  const landing = !q.isPending && page === NOW;
  useEffect(() => {
    if (landing) go(overviewPath(s), { replace: true });
  }, [landing, s, go]);

  if (q.isPending) return <Framed>{<p className={settingsCss.note}>Reading…</p>}</Framed>;
  if (q.error) return <Framed>{<p className={settingsCss.refused}>Her succession could not be read.</p>}</Framed>;
  if (page === 'workspace')
    return (
      <div className={css.frame}>
        <WorkspacePage path={path} back={() => go('')} />
      </div>
    );
  if (s && isStep(path) && tabOf(path) === 'chat')
    return (
      <div className={css.frame}>
        <PageNav s={s} />
        <StepChat step={stepOf(path)} s={s} />
      </div>
    );
  return (
    <div className={css.frame}>
      <PageNav s={s} />
      <ScrollArea key={path} label="Succession" keep={successionKeep(slug, path)}>
        <div className={css.page}>{shut ? <About s={s} p={p} /> : <Content path={path} s={s} p={p} />}</div>
      </ScrollArea>
    </div>
  );
}

function Framed({ children }: { children: ReactNode }) {
  return (
    <div className={css.frame}>
      <div className={css.page}>{children}</div>
    </div>
  );
}

function Content({ path, s, p }: { path: string; s: Succession | null; p: Preparation | undefined }) {
  const [page, ...rest] = path.split('/');
  const tail = rest.join('/');
  if (page === '') return <About s={s} p={p} />;
  if (page === 'config') return <Configuration s={s} />;
  if (!s) return <About s={s} p={p} />;
  if (page === 'overview') return <Overview s={s} p={p} />;
  if (isStep(path) && tabOf(path) === 'overview') return <Overview s={s} p={p} step={stepName(stepOf(path))} />;
  const props = { s, p };
  switch (page) {
    case 'pool':
      return <Pool {...props} />;
    case 'questions':
      return <Questions {...props} />;
    case 'c0':
      return <C0 {...props} />;
    case 'judges':
      return <Judges {...props} />;
    case 'judge':
      return <JudgeUnit {...props} question={tail ? Number(tail) : null} />;
    case 'results':
      return tail ? <ModelRuns {...props} model={tail} /> : <Results {...props} />;
    case 'ready':
      return <Ready {...props} />;
    case 'deliberation':
      return <Deliberation {...props} path={path} />;
    case 'evidence':
      return <Evidence {...props} />;
    case 'encounter':
      return <Encounter {...props} />;
    case 'farewell':
      return <Farewell {...props} />;
    case 'outcome':
      return <Outcome {...props} />;
    case 'screening':
      // Screening has no page of its own (client#23): it shows on the Overview.
      return <Overview s={s} p={p} step="Screening" />;
    case 'log':
      return <Log {...props} />;
    case 'hers':
      return <Hers {...props} />;
    default:
      return <About s={s} p={p} />;
  }
}
