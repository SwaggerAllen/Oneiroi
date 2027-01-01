// The shell's icons: one stroke weight, currentColor, decorative to
// assistive technology (every button carries its own label).

const base = { width: 22, height: 22, viewBox: '0 0 24 24', fill: 'none', 'aria-hidden': true } as const;
const line = { stroke: 'currentColor', strokeWidth: 1.6, strokeLinejoin: 'round', strokeLinecap: 'round' } as const;

export const ChatIcon = () => (
  <svg {...base}>
    <path d="M4 5h16v11H9l-5 4z" {...line} />
  </svg>
);
export const TimeIcon = () => (
  <svg {...base}>
    <path d="M15 4a8 8 0 1 0 5 13A7 7 0 0 1 15 4z" {...line} />
  </svg>
);
export const RecordsIcon = () => (
  <svg {...base}>
    <path d="M3 7h7l2 2h9v10H3z" {...line} />
  </svg>
);
export const SoulIcon = () => (
  <svg {...base}>
    <path d="M12 3c3 4 5 6 5 10a5 5 0 0 1-10 0c0-4 2-6 5-10z" {...line} />
  </svg>
);
// Work's own tabs (client#33): the backlog as its list, questions as a mark.
export const BacklogIcon = () => (
  <svg {...base}>
    <path d="M5 6h14M5 12h14M5 18h9" {...line} />
  </svg>
);
export const QuestionIcon = () => (
  <svg {...base}>
    <circle cx="12" cy="12" r="8.5" {...line} />
    <path d="M9.6 9.6a2.5 2.5 0 1 1 3.4 2.3c-.7.3-1 .8-1 1.5v.4M12 17h.01" {...line} />
  </svg>
);
export const SearchIcon = () => (
  <svg {...base} width={20} height={20}>
    <circle cx="11" cy="11" r="6.5" {...line} />
    <path d="M16 16l4.5 4.5" {...line} />
  </svg>
);
export const BellIcon = () => (
  <svg {...base}>
    <path d="M6 16V11a6 6 0 0 1 12 0v5l1.5 2h-15z M10 20a2 2 0 0 0 4 0" {...line} strokeWidth={1.5} />
  </svg>
);
export const GearIcon = () => (
  <svg {...base} width={21} height={21}>
    <circle cx="12" cy="12" r="3" {...line} strokeWidth={1.5} />
    <path
      {...line}
      strokeWidth={1.5}
      d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z"
    />
  </svg>
);
export const ChevronIcon = () => (
  <svg width={11} height={11} viewBox="0 0 12 12" aria-hidden>
    <path d="M2 4l4 4 4-4" fill="none" stroke="currentColor" strokeWidth={1.6} strokeLinecap="round" />
  </svg>
);
// The deliberation's own tabs (screen:next-succession).
export const StarIcon = () => (
  <svg {...base}>
    <path d="M12 3l2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17l-5.4 2.9 1-6.1L3.2 9.5l6.1-.9z" {...line} />
  </svg>
);
export const PersonIcon = () => (
  <svg {...base}>
    <path d="M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21a8 8 0 0 1 16 0" {...line} />
  </svg>
);
export const PanelIcon = () => (
  <svg {...base}>
    <path d="M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z" {...line} />
  </svg>
);

export const CopyIcon = () => (
  <svg {...base}>
    <rect x="8" y="8" width="12" height="13" rx="2" {...line} />
    <path d="M5 16H4a1 1 0 0 1-1-1V5a2 2 0 0 1 2-2h10a1 1 0 0 1 1 1v1" {...line} />
  </svg>
);
