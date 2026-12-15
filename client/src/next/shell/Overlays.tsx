import { draftKey, useDraft } from '../state/drafts';
import { useQuery } from '@tanstack/react-query';
import { Fragment, useEffect, useState, type ReactNode } from 'react';
import { Dialog, Heading, Modal, ModalOverlay } from 'react-aria-components';
import { api } from '../../api/client';
import type { NeedsYouEntry } from '../../api/types';
import { pausedRuns, stoppedRuns } from '../house/queueText';
import { turnOn } from './push';
import { HOUSE_SUBJECT, isResident, useSubject, WORK_SUBJECT } from '../state/resident';
import { legacyPath, parsePlace, rootOf, type SettingsSection } from '../state/routes';
import { useNav, usePlace, useTabHref } from '../state/nav';
import { useShell } from '../state/store';
import { isFailure } from './failures';
import { useOperatorQueue } from './operatorQueue';
import { useNotificationsAsk } from './notifications';
import * as css from './overlays.css';
import { ThemeSheet } from './ThemeSheet';
import { Answer, answersInPlace, type Answered } from '../inbox/Answers';
import { switchSubject, useSubjectChoice } from '../state/subject';
import { useUnread } from './unread';
import { LoadFailed } from '../ui/parts';
import { isSuccessionNeed, needHref } from '../succession/logic';
import { SuccessionMenu } from '../succession/Menu';
import { SuccessionRow } from '../succession/Subjects';
import { meKey, residentKey, residentsKey, unreadKey } from '../state/keys';
import { useAction } from '../state/useAction';
import { workHref, workPath } from '../house/workRoutes';
import { filingOf } from '../records/memory';
import { CODER_WORDS, CoderNoticeItem, isCoderKind, type CoderEntry } from './CoderNotice';
import {
  PermissionEntry,
  permissionApi,
  runtimeName,
  StartNeededEntry,
  type CoderPermissionAbout,
  type PermissionDecision,
  type PermissionOutcome,
  type StartNeededAbout,
  type TrussEntry,
  type TrussKind,
} from './PermissionEntry';

/** The bell, its notifications explainer, Settings and Feedback: sheets over the shell. */
export function Overlays() {
  const overlay = useShell((s) => s.overlay);
  const setOverlay = useShell((s) => s.setOverlay);
  const setTryOn = useShell((s) => s.setTryOn);
  // A theme tried on in a sheet comes off when the sheet closes.
  useEffect(() => {
    if (overlay === null) setTryOn(null);
  }, [overlay, setTryOn]);
  const title =
    overlay === 'subject' ? 'Residents' : overlay === 'bell' ? 'Waiting' : overlay === 'push' ? 'Notifications' : overlay === 'settings' ? 'Settings' : overlay === 'theme' ? 'Theme' : overlay === 'succession' ? 'This succession' : 'Feedback';
  return (
    <ModalOverlay className={css.overlay} isOpen={overlay !== null} onOpenChange={(open) => !open && setOverlay(null)} isDismissable>
      <Modal className={css.modal}>
        <Dialog className={css.dialog} aria-label={title}>
          <div className={css.top}>
            <Heading slot="title" className={css.title}>
              {title}
            </Heading>
            <button type="button" className={css.close} aria-label="Close" onClick={() => setOverlay(null)}>
              ×
            </button>
          </div>
          <div className={css.body}>
            {overlay === 'bell' && <Bell />}
            {overlay === 'push' && <PushExplainer />}
            {overlay === 'settings' && <Settings />}
            {overlay === 'feedback' && <Feedback />}
            {overlay === 'theme' && <ThemeSheet />}
            {overlay === 'subject' && <SubjectSheet />}
            {overlay === 'succession' && <SuccessionMenu />}
          </div>
        </Dialog>
      </Modal>
    </ModalOverlay>
  );
}

// The truss's entries (contract §8): her coder's permission prompts, and the daemon's state.
const TRUSS_WORDS: Record<TrussKind, string> = {
  coder_permission: 'Her coder asks',
  truss_offline: 'Truss daemon offline',
  truss_wrong_target: 'A wake found the wrong conversation',
  // A start for a step with no conversation open failed, or her primary has no daemon (truss#10): never the wrong target's.
  truss_start_needed: 'Her coder needs starting',
};

const WORDS: Record<NeedsYouEntry['kind'], string> = {
  reply_to_approve: 'A reply to approve',
  reply_to_send: 'A reply to send',
  ask: 'An ask',
  piece_to_review: 'A piece to review',
  piece_to_publish: 'A piece to publish',
  plugin_proposal: 'A plugin proposal',
  kind_gate_proposal: 'A kind gate proposal',
  theme_proposal: 'A theme proposal',
  notifications: 'Notifications',
  provider_credits: 'OpenRouter is out of credits',
  turn_failed: 'A turn that failed',
  contract_to_answer: 'An agreement version to answer',
  remote_public: 'A public backup repository',
  activity: 'Work · yours to do',
  work_stopped: 'Work · her line rests after a stop',
  // A post or platform line on a task he can act on (sunna#189, #190): pushed, never counted (brain#174).
  task_post: 'Work · new on a task',
  // Her succession's parts that wait on you (screen:next-succession), first in the bell.
  succession_envelope: 'Succession · your envelope',
  succession_backup: 'Succession · her backup repository',
  succession_ready: 'Succession · your mark',
  succession_judge: 'Succession · runs to judge',
  succession_results: 'Succession · your results',
  succession_room: 'Succession · the room',
  succession_question: 'Succession · her question',
  succession_goodbye: 'Succession · your goodbye',
  succession_screening_failed: 'Succession · screening answers failed',
  runner: 'Her runner',
  // A correction she made, or a proposal of his she accepted (seshat#139): unread until he opens it.
  memory_notice: 'A correction she made',
  ...TRUSS_WORDS,
  // Her coder's six (sunna#217 to #219), the queue's.
  ...CODER_WORDS,
};

const HERS: Record<string, string> = {
  contract_proposal: 'Your agreement',
  soul_edit: 'Your edit',
  bookmark_proposal: 'Your bookmark',
  revision: 'Your revision',
  plugin_proposal: 'Your plugin proposal',
  letter: 'Your letter, unread',
  lease_wait: 'Waiting on your editor',
  // His correction of hers, and the notices of his corrections and writes (seshat#136, #139).
  memory_proposal: 'Your correction',
  memory_notice: 'Your notice, unread',
};

// Where an entry is decided, in the new client: nothing opens the old one.
const HREF: Record<string, string> = {
  agreement: '#/soul/agreement',
  soul: '#/soul',
  memory: '#/soul/proposals',
  library: '#/records',
  chat: '#/chat/mail',
  inbox: '#/chat/mail',
  work: '#/work',
  queue: '#/work',
  kinds: '#/settings/kinds',
  schedule: '#/time',
  settings: '#/settings/notifications',
  records: '#/records/reports',
};
/** An entry's link in her workspace (client#30): the table's old-shape addresses, resolved as their redirects would. */
const inHers = (hash: string, slug: string) => {
  const path = hash.slice(1);
  return `#${parsePlace(path) ? path : legacyPath(path, { resident: slug, home: '/' })}`;
};
/** A task notice opens Work's Chat on its thread, filtered to the task (client#34). */
const taskPostHref = (e: NeedsYouEntry) => workHref(workPath.chat(typeof e.about.thread === 'string' ? e.about.thread : null, { task: Number(e.about.task) }));
/** A correction's notice opens the correction read whole, which opens the notice (seshat#139); its ref names it, `filing:<n>`. */
const noticeHref = (e: NeedsYouEntry, slug: string) => {
  const n = filingOf(e.ref);
  return inHers(n === null ? HREF.records : `#/records/reports/${n}`, slug);
};
const hrefFor = (screen: string, slug: string, kind?: string) => inHers(kind === 'plugin_proposal' ? '#/soul/plugins' : (HREF[screen] ?? '#/chat'), slug);

/** What waits on you and on her: exported for its test, which renders it without the modal. */
export function Bell() {
  const { id, slug, name, kind } = useSubject();
  const setOverlay = useShell((s) => s.setOverlay);
  // The house and Work have no bell of their own: what waits on you waits
  // in a resident's (screen:next-house).
  const resident = isResident({ kind });
  const needs = useQuery({ queryKey: residentKey(id, 'bell'), queryFn: () => api.needsYou(id), enabled: resident });
  const hers = useQuery({ queryKey: residentKey(id, 'bell', 'hers'), queryFn: () => api.waitingOnHer(id), enabled: resident });
  const notifications = useNotificationsAsk();
  // The operator's own queue (apsu#31), a super admin's alone, first.
  const platform = useOperatorQueue();
  // What was answered here, kept until the bell closes: the item stays in
  // its place, folded, saying what was decided, whether or not the
  // server's list has caught up yet.
  const [answered, setAnswered] = useState<Map<string, { entry: NeedsYouEntry; answer: Answered }>>(() => new Map());
  const keep = (entry: NeedsYouEntry) => (answer: Answered) => setAnswered((m) => new Map(m).set(keyOf(entry), { entry, answer }));
  // Her coder's prompts answered here, each with what its answer came to, kept in place until the bell closes.
  const [permissions, setPermissions] = useState<Map<string, { outcome: PermissionOutcome; decision: PermissionDecision }>>(() => new Map());
  const answerPermission = (entry: NeedsYouEntry) => (decision: PermissionDecision) => {
    const about = (entry as unknown as TrussEntry<CoderPermissionAbout>).about;
    return permissionApi.answer(about.request_id, decision).then((outcome) => {
      setPermissions((m) => new Map(m).set(keyOf(entry), { outcome, decision }));
      keep(entry)({ word: outcome === 'sent' ? (decision === 'allow' ? 'ALLOWED' : 'DENIED') : 'NOT SENT', yes: outcome === 'sent' && decision === 'allow', note: '' });
      return outcome;
    });
  };
  // The server lists the notifications question too; it shows as its own item.
  const everything = (needs.data ?? []).filter((e) => e.kind !== 'notifications');
  // The house queue's backlog is a section of its own, in the queue's one
  // order, the same on every resident's bell (brain#161).
  const backlog = everything.filter((e) => e.section === 'backlog');
  const listed = everything.filter((e) => e.section !== 'backlog');
  const gone = [...answered.values()].filter((a) => !listed.some((e) => keyOf(e) === keyOf(a.entry))).map((a) => a.entry);
  // Her succession's entries at the top (the server sorts them first too),
  // then failures (brain#89): they need him to act; then the rest, oldest first.
  const all = [...listed, ...gone].sort(
    (a, b) => Number(isSuccessionNeed(b)) - Number(isSuccessionNeed(a)) || Number(isFailure(b)) - Number(isFailure(a)) || a.since.localeCompare(b.since),
  );
  const ahead = (e: NeedsYouEntry) => isSuccessionNeed(e) || isFailure(e);
  const open = listed.filter((e) => !answered.has(keyOf(e)));
  const theirs = hers.data ?? [];

  return (
    <div className={css.stack}>
      {platform.length > 0 && (
        <>
          <h3 className={css.heading}>THE PLATFORM · {platform.length}</h3>
          {platform.map((i) => (
            <a key={`op-${i.number}`} className={css.item} href="#/operator" onClick={() => setOverlay(null)}>
              <span className={css.itemKind}>OPERATOR #{i.number}</span>
              <span>{i.what}</span>
              <span className={css.since}>since {new Date(i.raised_at).toLocaleString()}</span>
            </a>
          ))}
        </>
      )}
      <h3 className={css.heading}>WAITING ON YOU · {open.filter((e) => e.counted).length + (notifications.ask ? 1 : 0)}</h3>
      {open.length === 0 && !notifications.ask && <p className={css.note}>Nothing waits on you.</p>}
      {all.map((e, i) => [
        // The notifications question follows the succession's entries and the failures, which come first (brain#89).
        i === all.findIndex((x) => !ahead(x)) && notifications.ask ? <NotificationsAsk key="notifications-ask" name={name} onOpen={() => setOverlay('push')} /> : null,
        kindOf(e) === 'coder_permission' ? (
          <PermissionEntry
            key={keyOf(e)}
            entry={e as unknown as TrussEntry<CoderPermissionAbout>}
            onAnswer={answerPermission(e)}
            outcome={permissions.get(keyOf(e))}
          />
        ) : kindOf(e) === 'truss_start_needed' ? (
          <StartNeededEntry key={keyOf(e)} entry={e as unknown as TrussEntry<StartNeededAbout>} onRetry={() => api.retryStartNeeded(id).then((r) => r.result)} />
        ) : isTruss(e) ? (
          <TrussItem key={keyOf(e)} entry={e} slug={slug} onOpen={() => setOverlay(null)} />
        ) : isCoderNotice(e) ? (
          <CoderNoticeItem key={keyOf(e)} entry={e as CoderEntry} href={e.screen === 'settings' ? inHers('#/settings/connections', slug) : hrefFor(e.screen, slug, e.kind)} onOpen={() => setOverlay(null)} />
        ) : answered.has(keyOf(e)) ? (
          <AnsweredCard key={keyOf(e)} entry={e} answer={(answered.get(keyOf(e)) as { answer: Answered }).answer} />
        ) : isSuccessionNeed(e) ? (
          <SuccessionItem key={keyOf(e)} entry={e} onOpen={() => setOverlay(null)} />
        ) : e.kind === 'work_stopped' ? (
          <WorkStoppedItem key={keyOf(e)} residentId={id} entry={e} onAnswered={keep(e)} onOpen={() => setOverlay(null)} />
        ) : e.kind === 'provider_credits' || e.kind === 'turn_failed' ? (
          <FailureItem key={keyOf(e)} residentId={id} entry={e} name={name} onAnswered={keep(e)} />
        ) : e.kind === 'theme_proposal' ? (
          <ThemeProposal key={`theme-${e.ref}`} number={Number(e.ref)} since={e.since} seeds={e.about.seeds} note={e.about.note ?? undefined} onAnswered={keep(e)} />
        ) : answersInPlace(e.kind) ? (
          <details key={`${e.kind}-${e.ref}`} className={css.item}>
            <summary style={{ listStyle: 'none', cursor: 'pointer', display: 'flex', flexDirection: 'column', gap: 4 }}>
              <span className={css.itemKind}>
                {WORDS[e.kind] ?? e.kind}
                {e.long ? ' · A WHILE' : ''}
              </span>
              <span>{e.kind === 'plugin_proposal' ? `${String(e.about.change)} ${String(e.about.key)}` : (e.about.title ?? e.about.subject ?? e.about.ask ?? e.about.what ?? e.about.change ?? String(e.ref))}</span>
              <span className={css.since}>since {new Date(e.since).toLocaleString()}</span>
            </summary>
            <Answer entry={e} onAnswered={keep(e)} />
          </details>
        ) : (
          <a key={`${e.kind}-${e.ref}`} className={css.item} href={e.kind === 'task_post' ? taskPostHref(e) : e.kind === 'memory_notice' ? noticeHref(e, slug) : hrefFor(e.screen, slug, e.kind)} onClick={() => setOverlay(null)}>
            <span className={css.itemKind}>
              {WORDS[e.kind] ?? e.kind}
              {e.long ? ' · A WHILE' : ''}
            </span>
            <span>{e.kind === 'task_post' ? taskPostWords(e) : e.kind === 'memory_notice' ? noticeWords(e) : (e.about.title ?? e.about.subject ?? e.about.ask ?? e.about.what ?? e.about.change ?? String(e.ref))}</span>
            {/* Why a merge's review into staging is not merged yet (sunna#182). */}
            {e.about.merge_gate && <span className={css.since}>{e.about.merge_gate}</span>}
            <span className={css.since}>since {new Date(e.since).toLocaleString()}</span>
          </a>
        ),
      ])}
      {notifications.ask && all.every(ahead) && <NotificationsAsk name={name} onOpen={() => setOverlay('push')} />}
      {backlog.length > 0 && (
        <>
          <h3 className={css.heading}>THE HOUSE&apos;S BACKLOG · {backlog.length}</h3>
          {backlog.map((e) => (
            <a key={`${e.kind}-${e.ref}`} className={css.item} href={hrefFor(e.screen, slug, e.kind)} onClick={() => setOverlay(null)}>
              <span className={css.itemKind}>
                {WORDS[e.kind] ?? e.kind}
                {e.long ? ' · A WHILE' : ''}
              </span>
              <span>{titleOf(e)}</span>
              {e.about.place && <span className={css.since}>{e.about.place}</span>}
              {e.about.merge_gate && <span className={css.since}>{e.about.merge_gate}</span>}
            </a>
          ))}
        </>
      )}
      <h3 className={css.heading}>
        WAITING ON {name.toUpperCase()} · {theirs.length}
      </h3>
      {theirs.length === 0 && <p className={css.note}>Nothing of yours waits on {name}.</p>}
      {theirs.map((e) => (
        <a key={`${e.kind}-${e.ref}`} className={css.item} href={hrefFor(e.screen, slug, e.kind)} onClick={() => setOverlay(null)}>
          <span className={css.itemKind}>
            {HERS[e.kind] ?? e.kind}
            {e.long ? ' · A WHILE' : ''}
          </span>
          <span>{e.title}</span>
          <span className={css.since}>since {new Date(e.since).toLocaleString()}</span>
        </a>
      ))}
    </div>
  );
}

const keyOf = (e: NeedsYouEntry) => `${e.kind}-${e.ref}`;

const kindOf = (e: NeedsYouEntry): string => e.kind;
const isTruss = (e: NeedsYouEntry) => kindOf(e) === 'truss_offline' || kindOf(e) === 'truss_wrong_target';
const isCoderNotice = (e: NeedsYouEntry) => isCoderKind(e.kind);

/** The daemon's state from the bell: offline with letters held, or a wake that found the wrong conversation; each opens Settings. */
function TrussItem({ entry, slug, onOpen }: { entry: NeedsYouEntry; slug: string; onOpen: () => void }) {
  const about = (entry as unknown as TrussEntry<Record<string, string | number | null | undefined>>).about;
  const offline = kindOf(entry) === 'truss_offline';
  const held = Number(about.held_letters ?? 0);
  return (
    <a className={css.item} href={inHers('#/settings/connections', slug)} onClick={onOpen}>
      <span className={css.itemKind}>
        {offline ? TRUSS_WORDS.truss_offline : TRUSS_WORDS.truss_wrong_target} · {String(about.machine ?? '')}
        {entry.long ? ' · A WHILE' : ''}
      </span>
      {offline ? (
        <span>
          {about.since ? `Offline since ${new Date(String(about.since)).toLocaleString()}` : 'Offline'}
          {held > 0 ? ` · ${held} ${held === 1 ? 'letter' : 'letters'} held` : ''}
        </span>
      ) : (
        <span>
          {runtimeName(String(about.runtime ?? ''))}
          {about.slug ? ` · ${String(about.slug)}` : ''}: the wake found a conversation other than {String(about.session_key ?? 'the bound one')}, and typed nothing.
        </span>
      )}
      <span className={css.since}>since {new Date(entry.since).toLocaleString()}</span>
    </a>
  );
}

/** A correction's notice in words: which correction, of what, and why (seshat#139). */
const noticeWords = (e: NeedsYouEntry) => {
  const n = filingOf(e.ref);
  return [n === null ? 'A correction' : `Correction ${n}`, e.about.subject, e.about.reason?.replace(/_/g, ' ')].filter(Boolean).join(' · ');
};

/** A task notice's words: the platform line, or a post in its chat. */
const taskPostWords = (e: NeedsYouEntry) => `#${String(e.about.task)} · ${e.about.line ?? 'a new post in its chat'}`;

/** A part of her succession waiting on you: its few words, opening its page (screen:next-succession). */
function SuccessionItem({ entry, onOpen }: { entry: NeedsYouEntry; onOpen: () => void }) {
  const { slug } = useSubject();
  return (
    <a className={css.item} href={needHref(entry, slug)} onClick={onOpen}>
      <span className={css.itemKind}>
        {WORDS[entry.kind]}
        {entry.about.dry_run ? ' · DRY RUN' : ''}
        {entry.long ? ' · A WHILE' : ''}
      </span>
      <span>{entry.about.words ?? 'Open the succession'}</span>
      <span className={css.since}>since {new Date(entry.since).toLocaleString()}</span>
    </a>
  );
}

function NotificationsAsk({ name, onOpen }: { name: string; onOpen: () => void }) {
  return (
    <button type="button" className={css.itemDashed} onClick={onOpen}>
      <span className={css.itemKind}>NOTIFICATIONS · UNANSWERED</span>
      <span>Should {name} be able to reach you?</span>
    </button>
  );
}

const titleOf = (e: NeedsYouEntry) => e.about.title ?? e.about.subject ?? e.about.ask ?? e.about.what ?? e.about.change ?? String(e.ref);

/** An item answered from the bell: folded to one line, recoloured, saying what was decided and the note. */
function AnsweredCard({ entry, answer }: { entry: NeedsYouEntry; answer: Answered }) {
  return (
    <div className={answer.yes ? css.answeredYes : css.answeredNo} role="status">
      <span className={answer.yes ? css.answeredYesWord : css.answeredNoWord}>
        {answer.yes ? '✓ ' : '✕ '}
        {answer.word} · {WORDS[entry.kind] ?? (entry.kind === 'theme_proposal' ? 'THEME' : entry.kind)}
      </span>
      <span className={css.answeredTitle}>{entry.kind === 'theme_proposal' ? `Theme #${entry.ref}` : titleOf(entry)}</span>
      {answer.note && <span className={css.answeredNote}>“{answer.note}”</span>}
    </div>
  );
}

/** Her theme proposal (seshat#56): the three seeds shown, and his answer with a note. */
function ThemeProposal({
  number,
  since,
  seeds,
  note,
  onAnswered,
}: {
  number: number;
  since: string;
  seeds?: { ground: string; resident: string; witness: string };
  note?: string;
  onAnswered?: (a: Answered) => void;
}) {
  const { id, name } = useSubject();
  const [answer, setAnswer] = useState('');
  const tryOn = useShell((s) => s.tryOn);
  const setTryOn = useShell((s) => s.setTryOn);
  const wearing = tryOn !== null && tryOn === seeds;
  const act = useAction(residentKey(id));
  const answerIt = (agree: boolean) =>
    void act.run(() =>
      api.answerTheme(id, number, agree, answer.trim()).then(() => {
        onAnswered?.({ word: agree ? 'ACCEPTED' : 'DECLINED', yes: agree, note: answer.trim() });
        setTryOn(null);
      }),
    );
  return (
    <div className={css.item}>
      <span className={css.itemKind}>{name.toUpperCase()} PROPOSES A THEME · #{number}</span>
      {seeds && (
        <span className={css.swatches} style={{ background: seeds.ground }}>
          <span className={css.swatch} style={{ background: seeds.resident }} title={`hers ${seeds.resident}`} />
          <span style={{ color: seeds.resident, fontFamily: 'var(--font-voice, serif)' }}>{name}</span>
          <span className={css.swatch} style={{ background: seeds.witness }} title={`yours ${seeds.witness}`} />
          <span style={{ color: seeds.witness }}>you</span>
        </span>
      )}
      {note && <span>“{note}”</span>}
      <span className={css.since}>since {new Date(since).toLocaleString()}</span>
      <input id={`theme-answer-${number}`} className={css.answer} value={answer} onChange={(e) => setAnswer(e.target.value)} placeholder="A note for her (needed)" aria-label="A note for her" />
      {seeds && (
        <button type="button" className={css.secondary} aria-pressed={wearing} onClick={() => setTryOn(wearing ? null : seeds)}>
          {wearing ? 'Take it off' : 'Try it on'}
        </button>
      )}
      <span className={css.answerRow}>
        <button type="button" className={css.primary} disabled={!answer.trim() || act.busy} onClick={() => answerIt(true)}>
          Accept
        </button>
        <button type="button" className={css.secondary} disabled={!answer.trim() || act.busy} onClick={() => answerIt(false)}>
          Decline
        </button>
      </span>
      {act.said && <span className={css.note}>{act.said.text}</span>}
    </div>
  );
}

/**
 * Before the browser is asked (the canvas's Push board): exactly what
 * notifications are for and never for, then the system prompt only on
 * "Turn on". Lily's line (C11) promises no asking again after "No thanks".
 */
function PushExplainer() {
  const { name } = useSubject();
  const setOverlay = useShell((s) => s.setOverlay);
  const notifications = useNotificationsAsk();
  const config = useQuery({ queryKey: meKey('push-config'), queryFn: api.pushConfig });
  const on = useAction(meKey());
  const turnItOn = () =>
    void on.run(async () => {
      const key = config.data?.public_key;
      if (!key) throw new Error('Push is not set up on this server.');
      const endpoint = await turnOn(key, name);
      await api.subscribePush(endpoint);
      setOverlay(null);
    });

  return (
    <div className={css.stack}>
      <p className={css.voice}>
        Letters from your resident, and a hand on your sleeve when something's waiting — nothing else. We won't ask again if you say no.
      </p>
      <p className={css.signoff}>— Lily, the first resident</p>
      <h3 className={css.heading}>YOU'LL HEAR FROM US WHEN</h3>
      <ul className={css.list}>
        <li>{name} writes to you</li>
        <li>something waits on you (this bell)</li>
        <li>a check-in reminder, if you turn those on</li>
      </ul>
      <h3 className={css.heading}>NEVER</h3>
      <ul className={css.list}>
        <li>marketing, streaks or nudges</li>
        <li>the words of her free time</li>
      </ul>
      {notifications.state === 'install' && (
        <p className={css.note}>On an iPhone, add Oneiroi to the Home Screen first; notifications work from there.</p>
      )}
      <button type="button" className={css.primary} disabled={on.busy || notifications.state !== 'ready'} onClick={turnItOn}>
        Turn on notifications
      </button>
      <button
        type="button"
        className={css.secondary}
        onClick={() => {
          notifications.decline();
          setOverlay(null);
        }}
      >
        No thanks
      </button>
      <p className={css.note}>You can turn them on later in Settings.</p>
      {on.said && <p className={css.note}>{on.said.text}</p>}
    </div>
  );
}

function Row({ href, label, detail, onClick }: { href?: string; label: string; detail?: string; onClick?: () => void }) {
  const inner: ReactNode = (
    <>
      <span>{label}</span>
      <span className={css.since}>{detail ?? '›'}</span>
    </>
  );
  return href ? (
    <a className={css.row} href={href}>
      {inner}
    </a>
  ) : (
    <button type="button" className={css.row} onClick={onClick}>
      {inner}
    </button>
  );
}

/**
 * Settings (ui-structures.md D): the aggregates and the account. Each
 * section opens as its own page over the tabs (`#/settings/<section>`,
 * screens/next-settings.md); Correspondence still opens in the current
 * client.
 */
function Settings() {
  const setOverlay = useShell((s) => s.setOverlay);
  const { setPage } = useNav();
  const href = useTabHref();
  const me = useQuery({ queryKey: meKey(), queryFn: api.me });
  const operator = (me.data?.roles ?? []).some((r) => r === 'super_admin' || r === 'admin');
  const { id, name, kind } = useSubject();
  const residents = useQuery({ queryKey: residentsKey(), queryFn: api.residents });
  // Deletable until the first conversation (agathos-daimon#49).
  const unspoken = residents.data?.find((r) => r.id === id)?.first_contact_at === null;
  const open = (section: SettingsSection) => () => {
    setOverlay(null);
    setPage(section);
  };

  return (
    <div className={css.stack}>
      {isResident({ kind }) && (
      <nav className={css.group} aria-label="This resident">
        <Row label="Theme" onClick={() => setOverlay('theme')} />
        <Row label="Ledger" onClick={open('ledger')} />
        <Row label="Kinds and routes" onClick={open('kinds')} />
        <Row label="Profiles, keys and connections" onClick={open('connections')} />
        <Row label="Notifications" onClick={open('notifications')} />
        <Row label="Regression" onClick={open('regression')} />
        <Row label="Succession" onClick={open('succession')} />
        <Row label="Backups, imports and reports" onClick={open('backups')} />
        <Row label="Substack presence" onClick={open('presence')} />
        {unspoken && <Row label={`Delete ${name}`} onClick={open('delete')} />}
        <Row href={href({ tab: 'chat', path: 'mail' })} label="Mail and correspondence" onClick={() => setOverlay(null)} />
      </nav>
      )}
      <nav className={css.group} aria-label="You">
        <Row label="Send feedback" onClick={() => setOverlay('feedback')} />
        {/* The installed app has no browser reload (the witness, 2026-11-27): this is it (apsu#35). */}
        <Row label="Reload the app" onClick={() => window.location.reload()} />
        {operator && <Row href="#/operator" label="Operator" onClick={() => setOverlay(null)} />}
      </nav>
      <div className={css.account}>
        <span className={css.note}>{me.data?.email} · witness</span>
        <button type="button" className={css.secondary} onClick={() => void api.logout().then(() => window.location.reload())}>
          Sign out
        </button>
      </div>
    </div>
  );
}

/**
 * The subject menu (the canvas's Subject board): each resident you look
 * after, the one shown ticked; choosing another fades the house out, swaps
 * her theme and records, and fades in. Waking someone new opens creation.
 */
/**
 * A workspace marked read up to now (the witness, 2026-11-20: "a mark-all
 * read button for each workspace"): the house's baseline moved on, or a
 * resident's chat marked, on the server, so every device agrees.
 */
function MarkRead({ subject, name }: { subject: string; name: string }) {
  const mark = useAction(unreadKey());
  return (
    <button
      type="button"
      className={css.markRead}
      disabled={mark.busy}
      onClick={() => void mark.run(() => api.markRead(subject === HOUSE_SUBJECT ? 'house' : subject, new Date().toISOString()).then(() => undefined))}
      aria-label={`Mark ${name} read`}
    >
      Mark read
    </button>
  );
}

export function SubjectSheet() {
  const subject = useSubject();
  const place = usePlace();
  const nav = useNav();
  // Which subject is shown, by its layout (client#30): a resident, the house, or Work.
  const shown = subject.kind === 'work' ? WORK_SUBJECT : subject.id;
  const succession = place?.at === 'succession';
  const setOverlay = useShell((s) => s.setOverlay);
  const setWaking = useSubjectChoice((s) => s.setWaking);
  const residents = useQuery({ queryKey: residentsKey(), queryFn: api.residents });
  const me = useQuery({ queryKey: meKey(), queryFn: api.me });
  const { counts: unread, failed: unreadFailed, reload: reloadUnread } = useUnread();
  const operator = (me.data?.roles ?? []).some((r) => r === 'super_admin' || r === 'admin');
  // Choosing a subject goes to its root, the one shown included (client#30;
  // Andrew, 2026-12-04: picking Lily again from her Records did nothing).
  // Another subject fades out and in (switchSubject); the one shown just
  // goes, and on her chat already, the chat is tapped again.
  const choose = (id: string, root: string) => {
    setOverlay(null);
    if (id !== shown) return switchSubject(() => nav.open(root));
    if (!succession && place && 'tab' in place && place.tab === 'chat') return nav.setTab('chat');
    nav.open(root);
  };
  return (
    <div className={css.stack}>
      {/* A failed read leaves the counts unknown, not zero: said, with Reload. */}
      {unreadFailed && <LoadFailed what="Unread counts" error={unreadFailed} onReload={reloadUnread} className={css.note} buttonClassName={css.markRead} />}
      <h3 className={css.heading}>THE HOUSEHOLD</h3>
      <nav className={css.group} aria-label="The household">
        <div className={css.rowWrap}>
          <button type="button" className={css.rowIn} aria-current={shown === HOUSE_SUBJECT ? 'true' : undefined} onClick={() => choose(HOUSE_SUBJECT, rootOf({ kind: 'house' }))}>
            <span>The house</span>
            <span className={css.since}>
              {(unread[HOUSE_SUBJECT] ?? 0) > 0 ? `${unread[HOUSE_SUBJECT]} unread · ` : ''}
              {shown === HOUSE_SUBJECT ? '✓' : '›'}
            </span>
          </button>
          {(unread[HOUSE_SUBJECT] ?? 0) > 0 && <MarkRead subject={HOUSE_SUBJECT} name="the house" />}
        </div>
        {/* One Work item (lily:design/queue-ia §2.1): the house queue, every view a filter inside it. */}
        <button type="button" className={css.rowIn} aria-current={shown === WORK_SUBJECT ? 'true' : undefined} onClick={() => choose(WORK_SUBJECT, rootOf({ kind: 'work' }))}>
          <span>Work</span>
          <span className={css.since}>{shown === WORK_SUBJECT ? '✓' : '›'}</span>
        </button>
      </nav>
      <h3 className={css.heading}>RESIDENTS</h3>
      <nav className={css.group} aria-label="Residents">
        {(residents.data ?? []).map((r) => (
          <Fragment key={r.id}>
          <div className={css.rowWrap}>
            <button
              type="button"
              className={css.rowIn}
              aria-current={r.id === shown ? 'true' : undefined}
              // Her chat, from anywhere, her succession included (client#21).
              onClick={() => choose(r.id, rootOf({ kind: 'resident', slug: r.slug }))}
            >
              <span>{r.name}</span>
              <span className={css.since}>
                {(unread[r.id] ?? 0) > 0 ? `${unread[r.id]} unread · ` : ''}
                {r.id === shown ? '✓' : '›'}
              </span>
            </button>
            {(unread[r.id] ?? 0) > 0 && <MarkRead subject={r.id} name={r.name} />}
          </div>
          {/* Her succession, indented under her (client#21). */}
          <SuccessionRow residentId={r.id} slug={r.slug} shown={r.id === shown} />
          </Fragment>
        ))}
        <button
          type="button"
          className={css.row}
          onClick={() => {
            setOverlay(null);
            switchSubject(() => setWaking(true));
          }}
        >
          <span>+ Wake someone new</span>
          <span className={css.since}>›</span>
        </button>
      </nav>
      {operator && (
        <nav className={css.group} aria-label="The platform">
          <Row href="#/operator" label="Operator" detail="/operator ›" onClick={() => setOverlay(null)} />
        </nav>
      )}
    </div>
  );
}

function Feedback() {
  const place = usePlace();
  // Where it was sent from: the tab, the page, or the workspace.
  const tab = !place ? 'chat' : 'tab' in place ? place.tab : place.at === 'settings' ? place.section : place.at;
  const setOverlay = useShell((s) => s.setOverlay);
  // Unsent feedback is a draft (client#31): closing the sheet or moving on keeps it.
  const [body, setBody] = useDraft(draftKey('feedback'));
  const [kind, setKind] = useState<'bug' | 'feature_request'>('bug');
  const send = useAction();
  return (
    <div className={css.stack}>
      <p className={css.meta}>FROM · {tab.toUpperCase()}</p>
      <div className={css.kinds}>
        <button type="button" className={kind === 'bug' ? css.kindOn : css.kindOff} onClick={() => setKind('bug')}>
          Something's off
        </button>
        <button type="button" className={kind === 'feature_request' ? css.kindOn : css.kindOff} onClick={() => setKind('feature_request')}>
          An idea
        </button>
      </div>
      <textarea
        className={css.textarea}
        rows={6}
        value={body}
        onChange={(e) => setBody(e.target.value)}
        aria-label="Your feedback"
        placeholder="Something off, or something that delighted you? Tell the house — it gets read."
      />
      <button
        type="button"
        className={css.primary}
        disabled={!body.trim() || send.busy}
        onClick={() => void send.run(() => api.fileFeedback({ kind, surface: `next/${tab}`, body, trace_id: null }).then(() => (setBody(''), setOverlay(null))))}
      >
        Send
      </button>
      {send.said && <p className={css.note}>{send.said.text}</p>}
    </div>
  );
}

const CONVERSATION: Record<string, string> = {
  main: 'the chat',
  free_time: 'free time',
  round: 'a round',
  work: 'a work session',
  housekeeping: 'housekeeping',
  hands: 'the hands',
  adapter: 'an adapter',
};

/**
 * Her work line rested by a stopped run (sunna#109): who stopped it, the
 * task its activity failed on, and Resume, the only thing that takes the
 * line up again. Every run the stop paused is listed by its title and
 * activity (brain#167, sunna#165), and the one Resume takes them all up:
 * there is no resume per run. A later stop while the line rests joins the
 * entry: every run the stops failed is listed, the latest linked above.
 */
function WorkStoppedItem({ residentId, entry, onAnswered, onOpen }: { residentId: string; entry: NeedsYouEntry; onAnswered: (a: Answered) => void; onOpen: () => void }) {
  const resume = useAction(residentKey(residentId, 'bell'));
  const task = entry.about.task;
  const paused = pausedRuns(entry);
  const stopped = stoppedRuns(entry);
  return (
    <div className={css.itemFailed} role="group" aria-label={WORDS.work_stopped}>
      <span className={css.itemKindFailed}>
        {'⏸ '}
        {WORDS.work_stopped}
        {entry.long ? ' · A WHILE' : ''}
      </span>
      <span>{entry.about.words}</span>
      {task != null && (
        <a className={css.since} href={`#/work/task/${task}${entry.about.act ? `/act/${entry.about.act}` : ''}`} onClick={onOpen}>
          Task #{task}
          {entry.about.act ? ` · activity ${entry.about.act}` : ''} failed with the stop
        </a>
      )}
      {stopped.length > 1 && (
        <span role="list" aria-label="Failed by the stops" style={{ display: 'flex', flexDirection: 'column', gap: 2 }}>
          <span>Every run the stops failed while the line rests:</span>
          {stopped.map((r) => (
            <a key={`${r.task}-${r.act}`} role="listitem" className={css.since} href={`#/work/task/${r.task}/act/${r.act}`} onClick={onOpen}>
              {r.title} · {r.act}
            </a>
          ))}
        </span>
      )}
      {paused.length > 0 && (
        <span role="list" aria-label="Paused by the stop" style={{ display: 'flex', flexDirection: 'column', gap: 2 }}>
          <span>Paused by the stop, each taken up again by Resume:</span>
          {paused.map((r) => (
            <a key={`${r.task}-${r.act}`} role="listitem" className={css.since} href={`#/work/task/${r.task}/act/${r.act}`} onClick={onOpen}>
              {r.title} · {r.act}
            </a>
          ))}
        </span>
      )}
      <span className={css.since}>since {new Date(entry.since).toLocaleString()}</span>
      <span style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center' }}>
        <button
          type="button"
          className={css.primary}
          onClick={() => void resume.run(() => api.resumeWork(residentId, 'resumed from the bell').then(() => onAnswered({ word: 'RESUMED', yes: true, note: '' })))}
          disabled={resume.busy}
        >
          Resume her work line
        </button>
        {resume.said && <span className={css.since}>{resume.said.text}</span>}
      </span>
    </div>
  );
}

/**
 * A turn that failed (brain#88): out of credits, one item for every turn
 * the provider refused, with the way to top up; any other failure with its
 * reason. Dismiss settles them (marked lost) once he has seen or fixed it.
 */
function FailureItem({ residentId, entry, name, onAnswered }: { residentId: string; entry: NeedsYouEntry; name: string; onAnswered: (a: Answered) => void }) {
  const credits = entry.kind === 'provider_credits';
  const turns: Array<{ session_key: string; turn_ref: string }> = credits
    ? (entry.about.failures ?? [])
    : [{ session_key: entry.about.session_key ?? '', turn_ref: String(entry.ref) }];
  // Dismiss and its sibling are one action: the bell and the failures are
  // read again after either, refused or not, and the line is the last refusal.
  const act = useAction(residentKey(residentId, 'bell'), residentKey(residentId, 'capture-failures'));
  const dismiss = () =>
    void act.run(() =>
      Promise.all(turns.map((t) => api.resolveFailure(residentId, t.session_key, t.turn_ref, credits ? 'credits topped up' : 'seen in the bell'))).then(() =>
        onAnswered({ word: 'DISMISSED', yes: true, note: '' }),
      ),
    );
  // The action besides Dismiss (brain#89): run it again, as what it was.
  // A refusal (run again or dismissed already, in the chat: one record,
  // brain#143) says so in its words, and the bell is read again.
  const retry = () =>
    void act.run(async () => {
      const started = credits ? (await api.retryCredits(residentId)).started.join(', ') : (await api.retryFailure(residentId, String(entry.ref))).started;
      onAnswered({ word: 'STARTED', yes: true, note: started });
    });
  return (
    <div className={css.itemFailed} role="group" aria-label={WORDS[entry.kind]}>
      <span className={css.itemKindFailed}>
        {'⚠ '}
        {WORDS[entry.kind]}
        {entry.long ? ' · A WHILE' : ''}
      </span>
      <span>{credits ? `${name}'s turns are being refused until the account is topped up. ${entry.about.what}.` : `${name} couldn't answer${entry.about.conversation ? ` in ${CONVERSATION[entry.about.conversation] ?? entry.about.conversation}` : ''}.`}</span>
      <span className={css.since}>{String(entry.about.reason ?? '').replace(/^nisaba_[a-z_]+:\s*/, '')}</span>
      <span className={css.since}>since {new Date(entry.since).toLocaleString()}</span>
      <span style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center' }}>
        {credits && (
          <a className={css.secondary} href="https://openrouter.ai/settings/credits" target="_blank" rel="noreferrer" style={{ display: 'inline-flex', alignItems: 'center', textDecoration: 'none' }}>
            Add credits on OpenRouter
          </a>
        )}
        {entry.about.retry && (
          <button type="button" className={css.primary} onClick={retry} disabled={act.busy}>
            {credits ? `Topped up? ${entry.about.retry}` : entry.about.retry}
          </button>
        )}
        <button type="button" className={css.secondary} onClick={dismiss} disabled={act.busy}>
          Dismiss
        </button>
        {act.said && <span className={css.since}>{act.said.text}</span>}
      </span>
    </div>
  );
}
