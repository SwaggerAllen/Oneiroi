import type { TraversalItem, TraversalRun } from '../../api/types';
import * as css from '../inbox/inbox.css';
import { cutLine, routeLine } from './traversalLines';

// The traversal runs recorded on a turn, read back under "What she was
// given" (kumbukumbu#155, brain#178). Each run arrives already projected
// for the witness (kumbukumbu#152): a record he could not open by hand is
// absent with every route through it, and every count is the server's.
// Nothing here filters, recounts or fills in what the projection left out.

function Item({ item }: { item: TraversalItem }) {
  return (
    <li style={{ display: 'flex', flexDirection: 'column', gap: 2 }}>
      <span className={css.meta}>
        {/* A start item carries no rating (null): it was not reached by a hop's connections. */}
        {item.rating === null ? item.citation : `${item.citation} · rated ${item.rating}`}
      </span>
      {item.private ? (
        <span className={css.note}>From a private session she has not shared: its words aren't shown.</span>
      ) : (
        item.line && <span className={css.text}>{item.line}</span>
      )}
      <span className={css.note}>
        Why: {item.route.steps.length === 0 ? `a start (${item.route.start})` : routeLine(item.route)}
        {item.route_count > 1 && ` · 1 of ${item.route_count} routes`}
      </span>
      {item.routes.map((r, i) => (
        <span key={i} className={css.note}>
          Also: {routeLine(r)}
        </span>
      ))}
    </li>
  );
}

const whoseLine = { hers: 'Her expression', platform: "The platform's expression" };

// A splat's run (kumbukumbu/traversal#6, brain/bookmarks#2): whose
// expression it ran, the audience a tool splat named, and the withheld
// line as the server projected it for this reader, each entry sealed
// from him already left out. Only the citation, its domains and the
// decision are named; never a withheld record's words or a route.
function SplatHead({ splat }: { splat: NonNullable<TraversalRun['splat']> }) {
  return (
    <>
      <p className={css.note}>
        {whoseLine[splat.whose]}
        {splat.audience ? ` · for ${splat.audience}` : ''}
      </p>
      {splat.withheld.length > 0 && (
        <p className={css.note}>
          Withheld:{' '}
          {splat.withheld
            .map((w) => `${w.citation} (${[w.domains.join(', '), w.decision].filter(Boolean).join('; ')})`)
            .join(', ')}
        </p>
      )}
    </>
  );
}

/** One run's record, as the server projected it. */
export function TraversalRunView({ run }: { run: TraversalRun }) {
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
      <p className={css.meta}>
        <code>{run.expression}</code>
      </p>
      {run.splat && <SplatHead splat={run.splat} />}
      {run.continues && <p className={css.note}>Continues run {run.continues}.</p>}
      {run.refused ? (
        <p className={css.note}>Refused before it ran: {run.refused}</p>
      ) : (
        <>
          {run.hops.map((h) => (
            <div key={h.hop} style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
              <p className={css.meta}>
                Hop {h.hop} · {h.term}
              </p>
              {h.items.length === 0 ? (
                <p className={css.note}>Nothing reached here.</p>
              ) : (
                <ol style={{ margin: 0, paddingLeft: 18, display: 'flex', flexDirection: 'column', gap: 6 }}>
                  {h.items.map((it) => (
                    <Item key={it.citation} item={it} />
                  ))}
                </ol>
              )}
            </div>
          ))}
          {run.documents.length > 0 && <p className={css.note}>Documents delivered: {run.documents.join(', ')}</p>}
          {run.cuts.map((c, i) => (
            <p key={i} className={css.note}>
              {cutLine(c)}
            </p>
          ))}
          <p className={css.meta}>
            reached {run.reached} · filtered {run.filtered} · revisits {run.revisits}
          </p>
        </>
      )}
      {run.notices.map((n, i) => (
        <p key={i} className={css.note}>
          {n}
        </p>
      ))}
    </div>
  );
}

const runTitle = {
  default_context: "The index's run",
  citation_arrivals: 'Citation routes',
  tool: 'Her traversal',
};

const when = (at: string) => new Date(at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });

/** The traversals she ran in the turn, oldest first, each its own record. */
export function TraversalList({ runs }: { runs: TraversalRun[] }) {
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
      <p className={css.heading}>Traversals she ran</p>
      {runs.length === 0 ? (
        <p className={css.note}>She ran no traversal of her own this turn.</p>
      ) : (
        runs.map((r) => (
          <details key={r.id}>
            <summary className={css.summary}>
              {runTitle[r.origin]} · {when(r.at)}
              {r.refused ? ' · refused' : ''}
            </summary>
            <TraversalRunView run={r} />
          </details>
        ))
      )}
    </div>
  );
}
