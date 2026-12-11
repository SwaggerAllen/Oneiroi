import type { TraversalCut, TraversalRoute } from '../../api/types';

// The lines a traversal run reads as under "What she was given"
// (kumbukumbu#155): spelled from the server's record, never recomputed.

/** Why a record came: its start, then each connection crossed, with its label and score. */
export function routeLine(route: TraversalRoute): string {
  return route.steps.reduce((line, s) => `${line} → ${s.label}${s.via ? ` ${s.via}` : ''} (${s.score}) → ${s.to}`, route.start);
}

const CUT: Record<TraversalCut['kind'], string> = {
  fanout: 'the fan-out',
  results: 'results=',
  total: "the run's total",
};

export function cutLine(cut: TraversalCut): string {
  return `Hop ${cut.hop}: ${CUT[cut.kind]} held back ${cut.held_back}${cut.source ? ` from ${cut.source}` : ''}.`;
}
