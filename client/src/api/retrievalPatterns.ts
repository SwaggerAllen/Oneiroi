type MissClass = 'unknown' | 'deepened' | 'door' | 'near-missed' | 'unserved' | 'connected' | 'unconnected';
type ReachOutcome = 'used' | 'unused' | 'not given';
type Version = 'current' | 'pinned';

export interface ReachSummary {
  misses: number;
  unknown_by_reason: { reason: string | null; count: number }[];
  incomplete_by_tool: { tool: string; count: number }[];
}

export interface ReachRow {
  citation: string | null;
  target_kind: string | null;
  class: MissClass;
  outcome: ReachOutcome;
  via: string;
  version: Version;
  shape: string[];
  unknown_reason?: string | null;
  connection?: { type: string; label: string; hops: number } | null;
  grain?: 'session' | null;
}

export interface ReachRecord {
  rows: ReachRow[];
  markers: { tool: string; outcome: 'empty' | 'incomplete' }[];
  filing_numbers: number[];
  distinct_target_upper_bound: boolean;
  summary: ReachSummary;
}

export interface RetrievalPatternCount {
  day: string;
  conversation_kind: string;
  class: MissClass | null;
  outcome: ReachOutcome | 'empty' | 'incomplete';
  target_kind: string | null;
  via: string;
  version: Version | null;
  unknown_reason: string | null;
  connection_type: string | null;
  hops: number | null;
  flag: boolean;
  count: number;
}

export interface RetrievalPatterns {
  counts: RetrievalPatternCount[];
  summary: ReachSummary;
  unproven_tools: string[];
}
