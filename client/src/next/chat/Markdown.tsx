import type { ReactNode } from 'react';
import ReactMarkdown from 'react-markdown';
import remarkGfm from 'remark-gfm';
import { isResidentRecord, type Occurrence } from '../shell/citation';
import { citationLink, type ScreenKind } from '../shell/paths';
import { isResident, useSubject } from '../state/resident';
import { useServerName } from '../shell/serverName';
import { placeHref } from '../state/routes';
import { hardBreaks } from './breaks';
import { CITE_SCHEME, citationLabel, citationMatches, isOwn, linkCitations, readCite, toCitation, type Citation } from './cite';
import { screenOf, useCiteKinds } from './citeKinds';
import * as css from './chat.css';

function CitationChip({ cite, screen, onCite, children, fallback }: {
  cite: Omit<Occurrence, 'count'>;
  screen: ScreenKind;
  onCite?: (c: Citation) => void;
  children: ReactNode;
  fallback?: string;
}) {
  const server = useServerName();
  const own = !cite.malformed && screen.kind === 'resident' && isOwn(cite, screen.slug);
  if (own && onCite && isResidentRecord(cite)) {
    return (
      <button type="button" className={css.chip} onClick={() => onCite(toCitation(cite))}>
        {children}
      </button>
    );
  }
  const link = citationLink(screen, cite.string, server) ?? (fallback ? { href: fallback, external: false } : null);
  if (!link) return <span className={css.chipInert}>{children}</span>;
  if (own && onCite) {
    return (
      <a
        className={css.chip}
        href={link.href}
        onClick={(event) => {
          if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
          event.preventDefault();
          onCite(toCitation(cite));
        }}
      >
        {children}
      </a>
    );
  }
  return (
    <a className={css.chipElsewhere} href={link.href} {...(link.external ? { target: '_blank', rel: 'noreferrer noopener' } : {})}>
      {children}
    </a>
  );
}

/** Generated use-citations contain only the records this reader may open. */
export function UseCitations({ citations, onCite }: { citations?: string[]; onCite?: (c: Citation) => void }) {
  const screen = screenOf(useSubject());
  const slug = screen.kind === 'resident' ? screen.slug : '';
  return (
    <div className={css.useCitations}>
      <span>Citations you can see</span>
      {citations?.map((value) => {
        const cite = readCite(`${CITE_SCHEME}${value}`);
        if (!cite || cite.malformed) return null;
        const fallback = cite.form === 'resident' && cite.scope && !cite.server && isResidentRecord(cite)
          ? placeHref({ at: 'resident', slug: cite.scope, tab: 'records', path: `cite/${cite.kind}/${toCitation(cite).ref}` })
          : undefined;
        return (
          <CitationChip key={value} cite={cite} screen={screen} onCite={onCite} fallback={fallback}>
            {citationLabel(cite, slug)}
          </CitationChip>
        );
      })}
    </div>
  );
}

/** Text and citation chips for a letter body, whose prose is rendered verbatim. */
export function CitedText({ text, onCite }: { text: string; onCite: (c: Citation) => void }) {
  const screen = screenOf(useSubject());
  const kinds = useCiteKinds();
  const slug = screen.kind === 'resident' ? screen.slug : '';
  const parts: ReactNode[] = [];
  let last = 0;
  for (const cite of citationMatches(text, kinds)) {
    parts.push(text.slice(last, cite.at));
    parts.push(<CitationChip key={cite.at} cite={cite} screen={screen} onCite={onCite}>{citationLabel(cite, slug)}</CitationChip>);
    last = cite.end;
  }
  return <>{parts}{text.slice(last)}</>;
}

/** Her words as markdown, with each citation the grammar reads rendered as a chip (client#38, client#39). */
export function Markdown({ text, onCite, breaks = false }: { text: string; onCite: (c: Citation) => void; breaks?: boolean }) {
  const subject = useSubject();
  const kinds = useCiteKinds();
  const slug = isResident(subject) ? subject.slug : '';
  const screen = screenOf(subject);
  return (
    <div className={css.prose}>
      <ReactMarkdown
        remarkPlugins={[remarkGfm]}
        urlTransform={(url) => (url.startsWith(CITE_SCHEME) || /^(https?:|mailto:|#)/.test(url) ? url : '')}
        components={{
          a: ({ href, children }) => {
            const cite = href ? readCite(href) : null;
            if (cite) return <CitationChip cite={cite} screen={screen} onCite={onCite}>{children}</CitationChip>;
            return (
              <a href={href} target="_blank" rel="noreferrer noopener">
                {children}
              </a>
            );
          },
        }}
      >
        {linkCitations(breaks ? hardBreaks(text) : text, slug, kinds)}
      </ReactMarkdown>
    </div>
  );
}
