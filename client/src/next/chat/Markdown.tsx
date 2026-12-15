import ReactMarkdown from 'react-markdown';
import remarkGfm from 'remark-gfm';
import { citationLink } from '../shell/paths';
import { isResident, useSubject } from '../state/resident';
import { hardBreaks } from './breaks';
import { CITE_SCHEME, isOwn, linkCitations, readCite, toCitation, type Citation } from './cite';
import { screenOf, useCiteKinds } from './citeKinds';
import * as css from './chat.css';

/**
 * Her words, rendered: markdown with no raw HTML (react-markdown's
 * default), and every citation the grammar reads as a chip (client#38):
 * her own opens a peek; a house's, a succession's, a housemate's, a
 * server-qualified one and code's link where the app has a route (code
 * to its host), and are shown, unfollowed, where it has none.
 */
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
            if (cite && isOwn(cite, slug)) {
              return (
                <button type="button" className={css.chip} onClick={() => onCite(toCitation(cite))}>
                  {children}
                </button>
              );
            }
            if (cite) {
              const link = citationLink(screen, cite.string);
              if (!link) return <span className={css.chipInert}>{children}</span>;
              return (
                <a className={css.chipElsewhere} href={link.href} {...(link.external ? { target: '_blank', rel: 'noreferrer noopener' } : {})}>
                  {children}
                </a>
              );
            }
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
