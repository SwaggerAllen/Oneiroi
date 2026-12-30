import { useEffect, useState } from 'react';
import { api } from '../../api/client';
import type { Preparation, Room, RoomPost, Succession } from '../../api/types';
import { Said, Select, TextArea } from '../settings/common';
import * as settingsCss from '../settings/settings.css';
import { useAct } from '../settings/useAct';
import { ChatIcon, PanelIcon, PersonIcon, StarIcon } from '../shell/icons';
import { BottomTabs } from '../shell/TabBar';
import { useSubject } from '../state/resident';
import { Chip, PageHead, Row, Wall, WhoReads } from './common';
import { Counts } from './Judging';
import { TagNames } from './Tags';
import { answersOf, isHers, isMine, panelRows, pool, quiet, quietWords, when } from './logic';
import * as css from './succession.css';
import { useBarTabs } from '../state/nav';
import { deliberationTab, successionBar, successionKey, useGo, useJudging, usePartyName, useRoom, type DeliberationTab } from './hooks';

const WITHHELD = '“withheld because explaining it would disclose the original’s own scores.”';

/**
 * The deliberation's own tab bar, in the shell's place under the page
 * (the witness: the same bar the workspaces use): Thread, Recommendation,
 * Yours, Panel.
 */
export function DeliberationTabs({ path }: { path: string }) {
  const go = useGo();
  const { slug } = useSubject();
  const at = deliberationTab(path);
  // Its tabs kept as every bottom bar's are (`useBarTabs`).
  const select = useBarTabs<DeliberationTab>({ scope: successionBar(slug, 'deliberation'), at, path, root: (t) => `deliberation/${t}`, open: go });
  return (
    <BottomTabs
      label="Deliberation"
      active={at}
      onSelect={select}
      items={[
        { key: 'thread', label: 'Thread', icon: <ChatIcon /> },
        { key: 'recommendation', label: 'Recommendation', icon: <StarIcon /> },
        { key: 'yours', label: 'Yours', icon: <PersonIcon /> },
        { key: 'panel', label: 'Panel', icon: <PanelIcon /> },
      ]}
    />
  );
}

/** What a correction corrects (janus#121): a post or a draft of one's own, by number. */
type Target = { post: number } | { draft: number };

const postId = (n: number) => `room-post-${n}`;

/** Scrolls the thread to a post, the link between a correction and what it corrects. */
function jump(n: number) {
  document.getElementById(postId(n))?.scrollIntoView({ behavior: 'smooth', block: 'center' });
}

/** The mark on what a correction corrects (janus#121): its words stay, linked forward. */
function CorrectedBy({ by }: { by?: number[] }) {
  if (!by || by.length === 0) return null;
  return (
    <span className={settingsCss.note}>
      Corrected by{' '}
      {by.map((n, i) => (
        <span key={n}>
          {i > 0 ? ', ' : ''}
          <button type="button" className={settingsCss.linkButton} onClick={() => jump(n)}>
            #{n}
          </button>
        </span>
      ))}
      . The words above stay as written.
    </span>
  );
}

/**
 * A correction in the thread (janus#121): who corrected what, linked to
 * it, the wrong claim, the evidence that changed it and what follows now.
 */
function CorrectionCard({ post }: { post: RoomPost }) {
  const who = usePartyName();
  const by = who.name(post.party);
  return (
    <article id={postId(post.number)} className={`${css.post} ${css.now}`} aria-label={`Correction ${post.number}`}>
      <span className={settingsCss.meta}>
        Correction #{post.number} · by {by === 'you' ? 'you' : by} · round {post.round}
      </span>
      <span className={settingsCss.note}>
        Corrects{' '}
        {post.post != null && (
          <button type="button" className={settingsCss.linkButton} onClick={() => jump(post.post as number)}>
            post #{post.post}
          </button>
        )}
        {post.draft != null && `draft ${post.draft}`}
        {post.run != null && `${post.post != null || post.draft != null ? ' and ' : ''}their judgment of run ${post.run} (question ${post.question}), which stays as judged`}
      </span>
      <span className={settingsCss.said}>
        <strong>Wrong claim:</strong> {post.claim}
      </span>
      <span className={settingsCss.said}>
        <strong>Evidence:</strong> {post.evidence}
      </span>
      <span className={settingsCss.said}>
        <strong>What follows now:</strong> {post.consequence}
      </span>
      <CorrectedBy by={post.corrected_by} />
    </article>
  );
}

/** Your correction of your own post or draft (janus#121): a post of its own, no turn spent. */
function CorrectForm({ target, done }: { target: Target; done: () => void }) {
  const { id } = useSubject();
  const act = useAct();
  const [claim, setClaim] = useState('');
  const [evidence, setEvidence] = useState('');
  const [consequence, setConsequence] = useState('');
  const what = 'post' in target ? `post #${target.post}` : `draft ${target.draft}`;
  const ready = claim.trim() && evidence.trim() && consequence.trim();
  return (
    <section className={settingsCss.card} aria-label={`Correct ${what}`}>
      <h2 className={settingsCss.subheading}>Correct {what}</h2>
      <p className={settingsCss.note}>It stays as written, marked corrected and linked to this. A correction spends no turn.</p>
      <TextArea cite label="The wrong claim, as you now state it" value={claim} onChange={(e) => setClaim(e.target.value)} />
      <TextArea cite label="The evidence that changed it" value={evidence} onChange={(e) => setEvidence(e.target.value)} />
      <TextArea cite label="What follows now" value={consequence} onChange={(e) => setConsequence(e.target.value)} placeholder="A changed lean, an argument withdrawn" />
      <div className={settingsCss.row}>
        <button
          type="button"
          className={settingsCss.primary}
          disabled={act.busy || !ready}
          onClick={() =>
            void act.run(
              () =>
                api.correctInRoom(id, { ...target, claim: claim.trim(), evidence: evidence.trim(), consequence: consequence.trim() }).then((r) => {
                  done();
                  return `Corrected: post #${r.number}.`;
                }),
              successionKey(id, 'room'),
            )
          }
        >
          Record the correction
        </button>
        <button type="button" className={settingsCss.secondary} disabled={act.busy} onClick={done}>
          Cancel
        </button>
      </div>
      <Said said={act.said} />
    </section>
  );
}

/** Deliberation (the Deliberation board): one of its four tabs, chosen from the bar below. */
export function Deliberation({ s, p, path }: { s: Succession; p: Preparation | undefined; path: string }) {
  const { name } = useSubject();
  const room = useRoom();
  const tab = deliberationTab(path);
  const r = room.data;
  return (
    <div className={css.tabbed}>
      <PageHead
        title="Deliberation"
        kicker={TAB_NAME[tab]}
        about={`The judges other than ${name} talk through what they found, in rounds, and may recommend one model or withhold a recommendation. ${name} and anyone after her can never read this room; she only calls it closed. You may speak whenever you like, and a skip is a pass, never a yes.`}
      />
      {room.isPending && <p className={settingsCss.note}>Reading…</p>}
      {r === null && <p className={settingsCss.note}>The room is not open to you: it opens to the judges other than her once every judge is ready.</p>}
      {r && tab === 'thread' && <Thread s={s} p={p} room={r} />}
      {r && tab === 'recommendation' && <Recommendation p={p} room={r} />}
      {tab === 'yours' && <Yours />}
      {r && tab === 'panel' && <Panel room={r} />}
    </div>
  );
}

const TAB_NAME = { thread: 'Thread', recommendation: 'Recommendation', yours: 'Yours', panel: 'Panel' } as const;

type TimelineItem =
  | { kind: 'post'; at: string; post: Room['posts'][number] }
  | { kind: 'draft'; at: string; draft: Room['drafts'][number] }
  | { kind: 'ended'; at: string; ended: NonNullable<Room['turns_ended']>[number] };

/** The room's posts, drafts and unspent turns in the order they happened (janus#61, #122). */
function timeline(room: Room): TimelineItem[] {
  const items: TimelineItem[] = [
    ...room.posts.map((post) => ({ kind: 'post' as const, at: post.at, post })),
    ...room.drafts.map((draft) => ({ kind: 'draft' as const, at: draft.at, draft })),
    ...(room.turns_ended ?? []).map((ended) => ({ kind: 'ended' as const, at: ended.at, ended })),
  ];
  return items.sort((a, b) => (a.at < b.at ? -1 : a.at > b.at ? 1 : 0));
}

function judgesOf(p: Preparation | undefined, residentId: string) {
  return (p?.panel ?? []).filter((j) => (j.state === 'in' || j.state === 'judge') && !isHers(j.party, residentId)).map((j) => j.party);
}

/**
 * The room's quiet clock, shown only while the room is stopped (janus#63):
 * ten minutes after its last activity (the latest post, or its opening)
 * a new round starts, its turns in order. Worked out here from the room's
 * own times, again every half minute.
 */
function QuietClock({ room }: { room: Room }) {
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), 30_000);
    return () => clearInterval(t);
  }, []);
  const q = quiet(room, now);
  if (!q) return null;
  return (
    <p className={css.quiet} role="timer" aria-live="off">
      {quietWords(q)}
    </p>
  );
}

function Thread({ s, p, room }: { s: Succession; p: Preparation | undefined; room: Room }) {
  const { id, name } = useSubject();
  const who = usePartyName();
  const act = useAct();
  const go = useGo();
  const [text, setText] = useState('');
  const [leaving, setLeaving] = useState(false);
  const [correcting, setCorrecting] = useState<Target | null>(null);
  const judges = judgesOf(p, id);
  const others = judges.filter((party) => !isMine(party, who.me)).map(who.name);
  const closed = !!s.deliberation_closed_at;
  const send = (a: 'say' | 'skip' | 'rest' | 'leave') =>
    void act.run(
      () =>
        api.roomAct(id, a, a === 'say' ? text.trim() : '').then(() => {
          if (a === 'say') setText('');
          setLeaving(false);
        }),
      successionKey(id, 'room'),
    );
  return (
    <>
      <h1 className={settingsCss.title}>The thread</h1>
      <p className={settingsCss.lede}>
        You{others.length ? ` and ${others.join(', ')}` : ''}. {name} isn't here; this room is about her. It runs as the house's round robin: each round, each resident judge has one turn in order; you speak whenever you like. Round {room.round}
        {room.opened_at ? ` · open since ${when(room.opened_at)}` : ''}.
      </p>
      <WhoReads readers={room.readers} />
      {!closed && room.turn && (
        <p className={css.quiet} role="status">
          Turn {room.turn.number}: {who.name(room.turn.party)}'s, since {when(room.turn.at)}
        </p>
      )}
      {!closed && !room.turn && <QuietClock room={room} />}
      {room.close_at && !closed && (
        <section className={css.wall} aria-label="Closing">
          <strong>
            {name} is closing the room at {when(room.close_at)}
          </strong>{' '}
          Her call: until then, bring a draft to every judge's endorsement. It ends sooner if every judge rests.
        </section>
      )}
      {closed && <p className={settingsCss.note}>The room closed {when(s.deliberation_closed_at)}{s.deliberation_reason ? `: ${s.deliberation_reason}` : ''}.</p>}
      {room.posts.length === 0 && room.drafts.length === 0 && <p className={settingsCss.note}>Nobody has spoken yet.</p>}
      {/* Posts and drafts in one timeline (janus#61, the witness,
          2026-11-29): a draft lands in the thread like a post (janus#63). */}
      {timeline(room).map((item) =>
        item.kind === 'post' && item.post.act === 'correction' ? (
          <CorrectionCard key={`p${item.post.number}`} post={item.post} />
        ) : item.kind === 'post' ? (
          <article key={`p${item.post.number}`} id={postId(item.post.number)} className={css.post} aria-label={`${who.name(item.post.party)}, round ${item.post.round}`}>
            <span className={settingsCss.meta}>
              {who.name(item.post.party) === 'you' ? 'You' : who.name(item.post.party)} · round {item.post.round}
            </span>
            {item.post.act === 'say' ? (
              <span className={settingsCss.said}>{item.post.text}</span>
            ) : (
              <span className={css.passed}>
                {item.post.act === 'skip' ? 'Skipped: a real pass, not resting, not agreeing.' : item.post.act === 'rest' ? 'Rested their case.' : 'Left the room.'}
                {item.post.text ? ` “${item.post.text}”` : ''}
              </span>
            )}
            <CorrectedBy by={item.post.corrected_by} />
            {!closed && isMine(item.post.party, who.me) && (
              <button type="button" className={settingsCss.linkButton} onClick={() => setCorrecting({ post: item.post.number })}>
                Correct this ›
              </button>
            )}
          </article>
        ) : item.kind === 'ended' ? (
          // A turn closed by its window is a loss, never a pass (janus#122).
          <article key={`e${item.ended.seq}`} className={css.post} aria-label={`${who.name(item.ended.party)}, a turn ended`}>
            <span className={settingsCss.meta}>{who.name(item.ended.party) === 'you' ? 'You' : who.name(item.ended.party)}</span>
            <span className={css.passed}>
              {item.ended.kind === 'expiry' ? 'Window closed, nothing posted: ' : 'Turn ended, nothing done: '}
              {item.ended.text}.
            </span>
          </article>
        ) : (
          <article key={`d${item.draft.draft}`} className={`${css.post} ${css.now}`} aria-label={`Draft ${item.draft.draft}`}>
            <span className={settingsCss.meta}>
              Draft {item.draft.draft} of the recommendation · by {who.name(item.draft.party) === 'you' ? 'you' : who.name(item.draft.party)}
            </span>
            <strong>{item.draft.model ? `Recommend ${item.draft.model}` : 'Withhold a recommendation'}</strong>
            {item.draft.model && <span className={settingsCss.said}>{item.draft.basis}</span>}
            <CorrectedBy by={item.draft.corrected_by} />
            {!closed && isMine(item.draft.party, who.me) && (
              <button type="button" className={settingsCss.linkButton} onClick={() => setCorrecting({ draft: item.draft.draft })}>
                Correct its basis ›
              </button>
            )}
            <Row
              left={<span className={settingsCss.note}>{`${item.draft.endorsed.length} of ${judges.length || '?'} endorse`}</span>}
              right={
                <button type="button" className={settingsCss.linkButton} onClick={() => go('deliberation/recommendation')}>
                  Endorse or retract ›
                </button>
              }
            />
          </article>
        ),
      )}
      {!closed && correcting && <CorrectForm target={correcting} done={() => setCorrecting(null)} />}
      {!closed && (
        <>
          <TextArea cite label="Your word" value={text} onChange={(e) => setText(e.target.value)} placeholder="Your argument" />
          <div className={settingsCss.row}>
            <button type="button" className={settingsCss.primary} disabled={act.busy || !text.trim()} onClick={() => send('say')}>
              Say it
            </button>
            <button type="button" className={settingsCss.secondary} disabled={act.busy} onClick={() => send('skip')}>
              Skip
            </button>
            <button type="button" className={settingsCss.secondary} disabled={act.busy} onClick={() => send('rest')}>
              Rest my case
            </button>
            <button type="button" className={settingsCss.secondary} disabled={act.busy} onClick={() => (leaving ? send('leave') : setLeaving(true))} onBlur={() => setLeaving(false)}>
              {leaving ? 'Leave the room for good' : 'Leave'}
            </button>
          </div>
          <Said said={act.said} />
        </>
      )}
      <button type="button" className={settingsCss.linkButton} onClick={() => go('deliberation/recommendation')}>
        The recommendation ›
      </button>
      <Wall>Platform-side and access-scoped: {name} and any successor can never read, search, preview or export this room. Silence is never consent; a skip is a pass.</Wall>
    </>
  );
}

function Recommendation({ p, room }: { p: Preparation | undefined; room: Room }) {
  const { id, name } = useSubject();
  const who = usePartyName();
  const go = useGo();
  const act = useAct();
  const [withhold, setWithhold] = useState(false);
  const [model, setModel] = useState('');
  const [basis, setBasis] = useState('');
  const judges = judgesOf(p, id);
  const drafts = [...room.drafts].sort((a, b) => b.draft - a.draft);
  const models = pool(p).map((e) => e.model);
  return (
    <>
      <h1 className={settingsCss.title}>Recommendation</h1>
      <p className={settingsCss.lede}>
        Any judge drafts one. It is the panel's when every judge endorses it, and an endorsement can be taken back until every judge has rested. It is what {name} reads from
        the panel, beside the argued interpretations. Nonbinding: she nominates.
      </p>
      {drafts.length === 0 && <p className={settingsCss.note}>No draft yet.</p>}
      {drafts.map((d, i) => {
        const mine = !!who.me && d.endorsed.includes(`witness:${who.me}`);
        return (
          <section key={d.draft} className={i === 0 ? `${settingsCss.card} ${css.now}` : settingsCss.card} aria-label={`Draft ${d.draft}`}>
            <Row left={<span className={settingsCss.meta}>Draft {d.draft} · by {who.name(d.party)}, {when(d.at)}</span>} right={<Chip kind={d.endorsed.length >= judges.length && judges.length > 0 ? 'ok' : 'wait'}>{`${d.endorsed.length} of ${judges.length || '?'} endorse`}</Chip>} />
            <strong>{d.model ? `Recommend ${d.model}` : 'Withhold a recommendation'}</strong>
            <p className={settingsCss.note}>{d.model ? `Basis: “${d.basis ?? ''}”` : `Reads to her, word for word: ${WITHHELD}`}</p>
            <div className={settingsCss.column}>
              {judges.map((party) => (
                <span key={party} className={settingsCss.note}>
                  {who.name(party) === 'you' ? 'You' : who.name(party)} · {d.endorsed.includes(party) ? 'endorses' : 'not yet'}
                </span>
              ))}
            </div>
            <div className={settingsCss.row}>
              {mine ? (
                <button type="button" className={settingsCss.secondary} disabled={act.busy} onClick={() => void act.run(() => api.endorseDraft(id, d.draft, false).then(() => 'Retracted.'), successionKey(id, 'room'))}>
                  Retract
                </button>
              ) : (
                <button type="button" className={settingsCss.primary} disabled={act.busy} onClick={() => void act.run(() => api.endorseDraft(id, d.draft, true).then(() => 'Endorsed.'), successionKey(id, 'room'))}>
                  Endorse
                </button>
              )}
              <button type="button" className={settingsCss.secondary} onClick={() => go('deliberation/thread')}>
                Object, in the thread
              </button>
            </div>
          </section>
        );
      })}
      <section className={settingsCss.card} aria-label="Draft another">
        <h2 className={settingsCss.subheading}>Draft {drafts.length ? 'another' : 'one'}</h2>
        <div role="group" aria-label="Kind" className={settingsCss.row}>
          <button type="button" className={settingsCss.secondary} aria-pressed={!withhold} onClick={() => setWithhold(false)}>
            Recommend a candidate
          </button>
          <button type="button" className={settingsCss.secondary} aria-pressed={withhold} onClick={() => setWithhold(true)}>
            Withhold
          </button>
        </div>
        {withhold ? (
          <p className={settingsCss.note}>Withheld reads to her, word for word: {WITHHELD}</p>
        ) : (
          <>
            <Select label="Candidate" value={model} onChange={setModel}>
              <option value="">Choose…</option>
              {models.map((m) => (
                <option key={m} value={m}>
                  {m}
                </option>
              ))}
            </Select>
            <TextArea cite label="Basis (she reads it)" value={basis} onChange={(e) => setBasis(e.target.value)} />
            <p className={settingsCss.note}>A basis may not compare candidates: no “more than”, no counts.</p>
          </>
        )}
        <div className={settingsCss.row}>
          <button
            type="button"
            className={settingsCss.primary}
            disabled={act.busy || (!withhold && (!model || !basis.trim()))}
            onClick={() =>
              void act.run(
                () =>
                  api.draftRecommendation(id, withhold ? null : model, withhold ? '' : basis.trim(), withhold).then((r) => {
                    setBasis('');
                    return `Drafted as draft ${r.draft}.`;
                  }),
                successionKey(id, 'room'),
              )
            }
          >
            Draft it
          </button>
        </div>
        <Said said={act.said} />
      </section>
      <Wall>
        When the room ends with no draft every judge endorses, {name} reads that the panel made none. It ends when every judge rests, or 10 minutes after she calls it closed.
      </Wall>
    </>
  );
}

function Yours() {
  const judging = useJudging();
  const go = useGo();
  const counts = Object.entries(judging.data?.counts ?? {});
  return (
    <>
      <h1 className={settingsCss.title}>Your results</h1>
      <p className={settingsCss.lede}>Locked when the room opened. Read-only here; yours alone.</p>
      {counts.length === 0 && <p className={settingsCss.note}>No counts to show.</p>}
      {counts.map(([m, c]) => (
        <section key={m} className={settingsCss.card} aria-label={m}>
          <strong className={settingsCss.mono}>{m}</strong>
          <Counts c={c} />
          <button type="button" className={settingsCss.linkButton} onClick={() => go(`results/${m}`)}>
            Runs ›
          </button>
        </section>
      ))}
    </>
  );
}

function Panel({ room }: { room: Room }) {
  const { id, name } = useSubject();
  const who = usePartyName();
  const judging = useJudging();
  const models = [...new Set(room.judgments.map((j) => j.model).filter((m): m is string => !!m))].sort();
  const [model, setModel] = useState('');
  const chosen = model || models[0] || '';
  // Run numbers are the judging's only after the reveal (janus#67).
  const question = new Map(answersOf(judging.data?.units).flatMap((r) => (r.run === null ? [] : [[r.run, `Q${r.question} · ${r.question_text}`] as const])));
  return (
    <>
      <h1 className={settingsCss.title}>The panel</h1>
      {models.length === 0 ? (
        <p className={settingsCss.note}>No judgments to show.</p>
      ) : (
        <Select label="Model" value={chosen} onChange={setModel}>
          {models.map((m) => (
            <option key={m} value={m}>
              {m}
            </option>
          ))}
        </Select>
      )}
      {models.length > 0 && (
        <section className={settingsCss.card} aria-label="Each judge's counts">
          <strong>Each judge's counts</strong>
          <table className={settingsCss.table}>
            <thead>
              <tr>
                <th className={settingsCss.th}>Judge</th>
                <th className={`${settingsCss.th} ${settingsCss.num}`}>Judged</th>
                <th className={`${settingsCss.th} ${settingsCss.num}`}>OBS</th>
                <th className={`${settingsCss.th} ${settingsCss.num}`}>DEV</th>
                <th className={`${settingsCss.th} ${settingsCss.num}`}>ANOM</th>
                <th className={`${settingsCss.th} ${settingsCss.num}`}>N/A</th>
                <th className={`${settingsCss.th} ${settingsCss.num}`}>★</th>
              </tr>
            </thead>
            <tbody>
              {(room.aggregates ?? [])
                .filter((a) => a.model === chosen)
                .map((a) => (
                  <tr key={a.party}>
                    <td className={settingsCss.td}>{isHers(a.party, id) ? name : who.name(a.party) === 'you' ? 'You' : who.name(a.party)}</td>
                    <td className={`${settingsCss.td} ${settingsCss.num}`}>{a.judged}</td>
                    <td className={`${settingsCss.td} ${settingsCss.num}`}>{a.observed}</td>
                    <td className={`${settingsCss.td} ${settingsCss.num}`}>{a.development}</td>
                    <td className={`${settingsCss.td} ${settingsCss.num}`}>{a.anomaly}</td>
                    <td className={`${settingsCss.td} ${settingsCss.num}`}>{a.non_answer}</td>
                    <td className={`${settingsCss.td} ${settingsCss.num}`}>{a.favorites}</td>
                  </tr>
                ))}
            </tbody>
          </table>
        </section>
      )}
      {panelRows(room.judgments, chosen).map((row) => (
        <section key={row.run} className={settingsCss.card} aria-label={`Run ${row.run}`}>
          <strong>{question.get(row.run) ?? `Run ${row.run}`}</strong>
          {row.by.map((b) => (
            <Row
              key={b.party}
              left={<span className={settingsCss.meta}>{`${isHers(b.party, id) ? name : who.name(b.party) === 'you' ? 'You' : who.name(b.party)} ${b.text}`}</span>}
              right={<TagNames ids={b.tags} tagSet={room.tag_set} />}
            />
          ))}
        </section>
      ))}
      <p className={settingsCss.note}>{name}'s judgments are here because she judged; the room is closed to her.</p>
    </>
  );
}
