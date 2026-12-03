import { useEffect, useRef, type RefObject } from 'react';

/**
 * The list opens at its bottom and stays there while the reader is
 * there: whatever grows it (a thread read in, the mentions line, a
 * resident starting to think) keeps the newest in view. Scrolled up, it
 * is left where the reader put it.
 */
export function useStuckToBottom(): { scroll: RefObject<HTMLDivElement | null>; list: RefObject<HTMLDivElement | null> } {
  const scroll = useRef<HTMLDivElement>(null);
  const list = useRef<HTMLDivElement>(null);
  const stuck = useRef(true);
  useEffect(() => {
    const el = scroll.current;
    const inner = list.current;
    if (!el || !inner) return;
    const onScroll = () => {
      stuck.current = el.scrollHeight - el.scrollTop - el.clientHeight < 48;
    };
    el.addEventListener('scroll', onScroll, { passive: true });
    el.scrollTop = el.scrollHeight;
    if (typeof ResizeObserver === 'undefined') return () => el.removeEventListener('scroll', onScroll);
    const observer = new ResizeObserver(() => {
      if (stuck.current) el.scrollTop = el.scrollHeight;
    });
    observer.observe(inner);
    return () => {
      observer.disconnect();
      el.removeEventListener('scroll', onScroll);
    };
  }, []);
  return { scroll, list };
}
