import type { Resident } from '../api/types';

// Mock data shared across areas' stories (.storybook/README.md); an
// area's own shapes live in its story file or its fixtures.

export const NOW = '2026-11-30T10:00:00Z';

export const lily: Resident = {
  id: 'r1',
  slug: 'lily',
  name: 'Lily',
  state: 'awake',
  admission: 'open',
  first_contact_at: '2026-10-01T09:00:00Z',
  formation_until: null,
  chat_model: 'anthropic/claude-opus',
  custody: 'witness',
  export_wall: null,
  timezone: 'Europe/London',
  model_pinned_at: null,
  exported_through: 0,
  import: { source: null, attestation: null, not_transferred: [], reasons: {}, translated: null, told: true },
  remote: null,
  last_backup: { at: null, sequence: null, root: null, commit: null },
  created_at: '2026-09-30T09:00:00Z',
};

export const me = { account_id: 'a1', email: 'witness@example.com', name: 'Andrew', residents: ['r1'], roles: [] as string[] };

/** Text long enough to show how a block wraps and clips. */
export const LONG =
  'A paragraph long enough to wrap on any phone, with a word that will not break: Pneumonoultramicroscopicsilicovolcanoconiosis, and a link-like run https://example.com/a/very/long/path/that/keeps/going/and/going so the edges show where they fall.';
