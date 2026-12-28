import { api, RequestFailed, type HouseDoc, type HousePost } from '../../../api/client';
import { canonical, parse, ROOT_KINDS, STORED, type Occurrence } from '../citation';

// The picker's one read (client#48): selecting a result reads its target
// now, as the viewer, and the citation comes from that read's answer,
// never from the search hit. A failure inserts nothing: it leaves the
// result listed with the reason in words.

/** A resident as the picker names one. */
export interface Who {
  id: string;
  slug: string;
  name: string;
}

/** A document's reach to the house (seshat/household#8), as a result from another workspace carries it. */
export type Reach = 'open' | 'promotable';

/** What a result points at: nothing here is a citation until its read confirms one. */
export type Target =
  | { kind: 'house'; type: 'thread' | 'document' | 'charter'; path: string; title?: string | null; hit?: string | null }
  | { kind: 'reply'; thread: string; scope: string; id: string; number: number; commit: string; title: string; author: string; first: string; body: string }
  | { kind: 'doc'; owner: Who; path: string; title?: string | null; reach?: Reach }
  | { kind: 'record'; owner: Who; type: 'bookmark' | 'letter' | 'transcript'; ref: string; title?: string | null; snippet?: string | null; at?: string | null }
  | { kind: 'queue'; type: 'task' | 'step' | 'question'; ref: string }
  | { kind: 'scene'; title: string };

/** A confirmed citation: the exact string Insert places, its title, the notices above it and an optional excerpt, all from the read. */
export interface Confirmed {
  ok: true;
  citation: string;
  title: string;
  notices: string[];
  excerpt: string | null;
  reach?: Reach;
  owner?: Who;
  /** A resident's document's path and the commit the citation pins: what Propose promotion names. */
  promote?: { owner: Who; path: string; title: string; commit: string };
}

/** No citation: the reason in words; `gone` when the read refused it for access or absence (Recent deletes it), `network` when it failed for a network or server reason. */
export interface Refused {
  ok: false;
  reason: string;
  title?: string;
  notices?: string[];
  excerpt?: string | null;
  gone?: boolean;
  network?: boolean;
}

export type Read = Confirmed | Refused;

/** What the reads need beside the target: this server's name, the house's, and a resident to follow queue targets through. */
export interface ReadContext {
  server: string | null;
  house: string | null;
  /** The resident whose follow route reads a house queue target (the routes have no house follow). */
  followAs: string | null;
  /** A task's title by its number, from the queue read made in this opening. */
  taskTitle?: (n: number) => Promise<string | null>;
}

/** A result's reach in words, repeated in the preview (client#50). */
export const reachWords = (reach: Reach, owner?: Who) => (reach === 'open' ? 'Shared with the house' : `Private: only you and ${owner?.name ?? 'her'} can open this version until she promotes it`);

export const WORDS = {
  unnamed: 'This house has no name for citations yet',
  unconfirmed: "This result's version couldn't be confirmed",
  uncommitted: "This document's latest write isn't committed yet",
  noServer: "Can't form the full citation: this server's name isn't set",
  scene: "Scenes can't be cited yet",
  unsupported: "This result can't be cited here",
} as const;

const COMMIT = /^[0-9a-f]{7,40}$/;

/** Whether a failure is a network or server one (unchecked), rather than a refusal for access or absence (gone). */
export function isNetwork(e: unknown): boolean {
  return !(e instanceof RequestFailed) || e.status >= 500;
}

function failed(e: unknown): Refused {
  if (isNetwork(e)) return { ok: false, reason: "Couldn't read it: try again", network: true };
  return { ok: false, reason: (e as RequestFailed).error?.meaning ?? 'Not found', gone: true };
}

/** One citation from its parts: the grammar's canonical form, pinned at `pin`, with this server's name; or why not. */
export function form(short: string, pin: string | null, server: string | null): { ok: string } | { error: string } {
  const o = parse(short, STORED);
  if (!o || o.malformed) return { error: WORDS.unsupported };
  const c = canonical({ ...o, pin } as Occurrence, server);
  if ('ok' in c) return c;
  return { error: c.error === 'server_name_absent' ? WORDS.noServer : WORDS.unsupported };
}

const oneLine = (text: string | null | undefined, n = 80) => {
  const one = (text ?? '').replace(/\s+/g, ' ').trim();
  return one.length > n ? `${one.slice(0, n)}…` : one;
};
const firstLine = (text: string | null | undefined) => oneLine((text ?? '').split('\n').find((l) => l.trim() !== '') ?? '');
const excerptOf = (text: string | null | undefined) => {
  const t = (text ?? '').trim();
  return t ? (t.length > 280 ? `${t.slice(0, 280)}…` : t) : null;
};

/** A titled answer from a formed string: the string, or the refusal carrying the title so the preview still shows it. */
function titled(short: string, pin: string | null, ctx: ReadContext, rest: Omit<Confirmed, 'ok' | 'citation'>): Read {
  const f = form(short, pin, ctx.server);
  if ('error' in f) return { ok: false, reason: f.error, title: rest.title, notices: rest.notices, excerpt: rest.excerpt };
  return { ok: true, citation: f.ok, ...rest };
}

/** The reply number a post carries: its meta's, else its file's. */
export function replyNumber(post: HousePost): number | null {
  const n = Number(post.meta?.reply ?? /(?:^|\/)(\d+)-[^/]*$/.exec(post.path)?.[1]);
  return Number.isInteger(n) && n > 0 ? n : null;
}

/**
 * A house read checked against what was asked: its commit in full, and
 * the house's own citation of it naming that thread or document at that
 * commit (and the hit's, where the hit carries one).
 */
export function checkHouseRead(doc: HouseDoc, path: string, hit?: string | null): { scope: string; kind: 'thread' | 'doc'; ref: string; commit: string } | { error: string } {
  if (!doc.cited_as) return { error: WORDS.unnamed };
  const commit = doc.commit ?? '';
  if (!COMMIT.test(commit)) return { error: WORDS.unconfirmed };
  const o = parse(doc.cited_as, STORED);
  if (!o || o.malformed || o.form !== 'house' || !o.scope || (o.kind !== 'thread' && o.kind !== 'doc')) return { error: WORDS.unconfirmed };
  const want = path.startsWith('threads/') ? { kind: 'thread', ref: path.slice('threads/'.length) } : { kind: 'doc', ref: path };
  if (o.kind !== want.kind || o.ref !== want.ref || !o.pin || !commit.startsWith(o.pin)) return { error: WORDS.unconfirmed };
  if (hit) {
    const h = parse(hit, STORED);
    if (!h || h.form !== 'house' || h.scope !== o.scope || h.kind !== o.kind || h.identity !== o.identity) return { error: WORDS.unconfirmed };
  }
  return { scope: o.scope, kind: o.kind, ref: o.ref, commit };
}

/** A house thread's replies from one read, at that read's commit: one level, by number. */
export function repliesOf(doc: HouseDoc, scope: string, commit: string): Extract<Target, { kind: 'reply' }>[] {
  const id = doc.path.replace(/^threads\//, '');
  return (doc.replies ?? []).flatMap((post) => {
    const number = replyNumber(post);
    if (number === null) return [];
    return [{ kind: 'reply' as const, thread: doc.path, scope, id, number, commit, title: doc.title, author: post.meta?.by ?? 'someone', first: firstLine(post.body), body: post.body }];
  });
}

/** The title a reply's row and preview carry: its thread's title, number, author and first line. */
export const replyTitle = (r: Extract<Target, { kind: 'reply' }>) => `${r.title} · #${r.number} · ${r.author} · ${r.first}`;

/** A resident document's citation without its pin: `<slug>:<kind>/<ref>`, a root file's under `root`. */
export function docShort(slug: string, path: string): string {
  const slash = path.indexOf('/');
  return slash < 0 ? `${slug}:root/${path}` : `${slug}:${path}`;
}

const QUEUE_WORDS: Record<string, string> = { no_such_task: 'no such task', no_such_step: 'no such step', no_such_question: 'no such question' };

/** The one read of a target, as the viewer, now. */
export async function readTarget(t: Target, ctx: ReadContext): Promise<Read> {
  try {
    switch (t.kind) {
      case 'scene':
        return { ok: false, reason: WORDS.scene, title: t.title };
      case 'house': {
        const doc = await api.householdRead(t.path);
        const checked = checkHouseRead(doc, t.path, t.hit);
        if ('error' in checked) return { ok: false, reason: checked.error, title: doc.title || t.title || t.path };
        return titled(`${checked.scope}:${checked.kind}/${checked.ref}`, checked.commit, ctx, {
          title: doc.title || t.title || `${checked.kind} ${checked.ref}`,
          notices: [],
          excerpt: excerptOf(doc.trunk?.body ?? doc.content),
        });
      }
      case 'reply':
        // From the replies of the thread's one read, at its commit: no second read.
        return titled(`${t.scope}:thread/${t.id}/${t.number}`, t.commit, ctx, { title: replyTitle(t), notices: [], excerpt: excerptOf(t.body) });
      case 'doc':
        return await readDocument(t, ctx);
      case 'record':
        return await readRecord(t, ctx);
      case 'queue':
        return await readQueue(t, ctx);
    }
  } catch (e) {
    return failed(e);
  }
}

// Her document: its current committed version, then the pinned follow of it there, which must open that commit.
async function readDocument(t: Extract<Target, { kind: 'doc' }>, ctx: ReadContext): Promise<Read> {
  const v = await api.versions(t.owner.id, t.path);
  const current = v.versions.find((x) => x.current) ?? v.versions.find((x) => x.version === v.current);
  const shown = t.title || t.path;
  if (!current || !current.commit) return { ok: false, reason: WORDS.uncommitted, title: shown };
  const commit = current.commit;
  if (!COMMIT.test(commit)) return { ok: false, reason: WORDS.unconfirmed, title: shown };
  const short = docShort(t.owner.slug, t.path);
  const f = await api.citationFollow(t.owner.id, `${short}@${commit}`);
  if (!f.resolved) return { ok: false, reason: f.words ?? WORDS.unconfirmed, title: shown, gone: true };
  const opened = f.opens?.commit ?? '';
  if (!opened || !(opened.startsWith(commit) || commit.startsWith(opened))) return { ok: false, reason: WORDS.unconfirmed, title: shown };
  const title = f.label || shown;
  const read = titled(short, commit, ctx, { title, notices: f.notices.map((n) => n.words), excerpt: excerptOf(f.content), owner: t.owner, ...(t.reach ? { reach: t.reach } : {}) });
  return read.ok ? { ...read, promote: { owner: t.owner, path: t.path, title, commit } } : read;
}

// A bookmark, a letter or a transcript turn: its unpinned follow.
async function readRecord(t: Extract<Target, { kind: 'record' }>, ctx: ReadContext): Promise<Read> {
  const short = `${t.owner.slug}:${t.type}/${t.ref}`;
  const f = await api.citationFollow(t.owner.id, short);
  if (!f.resolved) return { ok: false, reason: f.words ?? 'Not found', title: t.title ?? undefined, gone: true };
  let title: string;
  if (t.type === 'letter') {
    // The first line of its words, its sender and date.
    const when = t.at ? t.at.slice(0, 10) : null;
    title = [firstLine(f.content) || null, f.label || t.title || null, when].filter(Boolean).join(' · ');
  } else if (t.type === 'transcript') {
    // The search hit's title and the start of its snippet; in Recent, the title kept.
    title = [t.title || f.label, t.snippet ? oneLine(t.snippet, 60) : null].filter(Boolean).join(' · ');
  } else {
    title = f.label || t.title || '';
  }
  return titled(short, null, ctx, { title: title || `${t.type} ${t.ref}`, notices: f.notices.map((n) => n.words), excerpt: excerptOf(f.content) });
}

// A task, step or question by number: one follow, its target the follow's own; a question's status from its read too.
async function readQueue(t: Extract<Target, { kind: 'queue' }>, ctx: ReadContext): Promise<Read> {
  if (!ctx.house) return { ok: false, reason: WORDS.unnamed };
  if (!ctx.followAs) return { ok: false, reason: WORDS.unsupported };
  const typed = `house/${ctx.house}:${t.type}/${t.ref}`;
  const f = await api.citationFollow(ctx.followAs, typed);
  if (!f.resolved) return { ok: false, reason: (f.reason && QUEUE_WORDS[f.reason]) || f.words || 'Not found', gone: true };
  const notices = f.notices.map((n) => n.words);
  const task = f.opens?.number ?? Number(t.ref.split('.')[0]);
  let type = t.type;
  let ref = t.ref;
  if (f.opens?.respell) {
    // An old question alias, respelled and said so (sunna#223).
    notices.unshift(`${t.ref} is an old name for question ${f.opens.respell}`);
    type = 'question';
    ref = f.opens.respell;
  }
  let title = f.label ?? `${type} ${ref}`;
  if (type === 'task') {
    const m = /^task #\d+ (.*) \([^)]*\), [a-z]+$/.exec(f.label ?? '');
    title = `#${task} ${m ? m[1] : ''}`.trim();
  } else {
    const taskTitle = (await ctx.taskTitle?.(task)) ?? null;
    if (type === 'step') {
      const verb = /^step \S+ (.*?) of task #/.exec(f.label ?? '')?.[1] ?? '';
      title = [`${ref} ${verb}`.trim(), taskTitle].filter(Boolean).join(' · ');
    } else {
      const q = (await api.queueQuestion(task, ref)).question;
      if (q.status === 'withdrawn' && !notices.some((n) => n.includes('withdrawn'))) notices.unshift('withdrawn');
      title = [`${ref} ${q.decision ?? ''}`.trim(), taskTitle ?? q.title].filter(Boolean).join(' · ');
    }
  }
  return titled(`house/${ctx.house}:${type}/${ref}`, null, ctx, { title, notices, excerpt: excerptOf(f.content) });
}

/** What a typed query names in the queue: `#n`, `T<n>` or `n` a task, `n.m` a step, `n.m/qk` a question; null for words. */
export function typedQueue(q: string): Extract<Target, { kind: 'queue' }> | null {
  const s = q.trim();
  let m = /^(?:#|T)?([1-9][0-9]*)$/.exec(s);
  if (m) return { kind: 'queue', type: 'task', ref: m[1] };
  m = /^([1-9][0-9]*\.[1-9][0-9]*)$/.exec(s);
  if (m) return { kind: 'queue', type: 'step', ref: m[1] };
  m = /^([1-9][0-9]*\.[1-9][0-9]*\/q[1-9][0-9]*)$/.exec(s);
  if (m) return { kind: 'queue', type: 'question', ref: m[1] };
  return null;
}

/**
 * A Recent entry read back as a target: its citation parsed, its scope
 * named; null when it does not parse as one citation of a kind the
 * picker reads (deleted unseen).
 */
export function targetOf(citation: string, residents: Who[]): Target | { reply: { thread: string; number: number } } | null {
  const o = parse(citation, STORED);
  if (!o || o.malformed || !o.scope) return null;
  if (o.form === 'house') {
    if (o.kind === 'task' || o.kind === 'step' || o.kind === 'question') return { kind: 'queue', type: o.kind, ref: o.ref };
    if (o.kind === 'thread') {
      const [id, n] = o.ref.split('/');
      if (n) return { reply: { thread: `threads/${id}`, number: Number(n) } };
      return { kind: 'house', type: 'thread', path: `threads/${id}` };
    }
    if (o.kind === 'doc') return { kind: 'house', type: o.ref === 'CONTRACT.md' ? 'charter' : 'document', path: o.ref };
    return null;
  }
  if (o.form !== 'resident') return null;
  const owner = residents.find((r) => r.slug === o.scope);
  if (!owner) return null;
  if (o.kind === 'bookmark' || o.kind === 'letter' || o.kind === 'transcript') return { kind: 'record', owner, type: o.kind, ref: o.ref };
  if (STORED.records.has(o.kind)) return null;
  return { kind: 'doc', owner, path: ROOT_KINDS.includes(o.kind) ? o.ref : `${o.kind}/${o.ref}` };
}
