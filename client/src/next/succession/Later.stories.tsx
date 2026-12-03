import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { PENDING } from '../../stories/mockApi';
import { Encounter, Evidence, Farewell, Hers, Log, Outcome } from './Later';
import { at, prep, reads } from './storyData';

// After deliberation (the Evidence, Encounter, Farewell, Outcome and
// Disclosure log boards): the states the page stories do not show.
const meta: Meta<typeof Evidence> = {
  title: 'Succession/Later',
  args: { p: prep },
};
export default meta;
type Story = StoryObj<typeof meta>;

const deciding = at('deciding');
const nominated = at('nominated', { nominee: 'a/mine', nominated_at: '2026-11-30T08:00:00Z', attempt: 1 });

export const EvidenceNothingServed: Story = { args: { s: deciding }, parameters: env({ api: reads(deciding, prep, { successionLog: { log: [] }, room: { room: null } }) }), render: (a) => <Evidence {...a} /> };
export const EncounterWaiting: Story = { args: { s: nominated }, parameters: env({ api: reads(nominated) }), render: (a) => <Encounter {...a} /> };
// The nominee's reading turn failed on OpenRouter's 402 (janus#147, client#29): the fold opens on the server's words, the turn to give right under them.
const readingFailed = at('nominated', {
  yours: true,
  nominee: 'a/mine',
  nominated_at: '2026-12-03T08:00:00Z',
  attempt: 1,
  reading_failed: { at: '2026-12-03T08:01:00Z', kind: 'nisaba_credits_exhausted', words: "The nominee's reading couldn't run: OpenRouter is out of credits. Add credits, then give the nominee a turn." },
});
export const EncounterReadingFailed: Story = { args: { s: readingFailed }, parameters: env({ api: reads(readingFailed) }), render: (a) => <Encounter {...a} /> };
export const EncounterConsented: Story = {
  args: {
    s: at('consenting', { yours: true, nominee: 'a/mine', nominee_joined_at: 'x', encounter_ended_at: '2026-11-30T09:00:00Z', attempt: 1 }),
    p: { ...prep, consents: [{ attempt: 1, party: 'nominee', yes: true, note: 'Yes, gladly.', at: '2026-11-30T09:10:00Z' }, { attempt: 1, party: 'original', yes: false, note: 'Not this one.', at: '2026-11-30T09:20:00Z' }] },
  },
  parameters: env({ api: reads(nominated) }),
  render: (a) => <Encounter {...a} />,
};
// The nominee's consent turn timed out (janus#144): a turn to give beside its "not yet".
export const ConsentTurnToGive: Story = {
  args: {
    s: at('consenting', { yours: true, nominee: 'a/mine', nominee_joined_at: 'x', encounter_ended_at: '2026-11-30T09:00:00Z', attempt: 1 }),
    p: { ...prep, consents: [{ attempt: 1, party: 'original', yes: true, note: 'Yes.', at: '2026-11-30T09:20:00Z' }] },
  },
  parameters: env({ api: reads(nominated) }),
  render: (a) => <Encounter {...a} />,
};
export const FarewellFinalAsked: Story = {
  args: { s: at('farewell', { nominee: 'a/mine', farewell_opened_at: '2026-11-30T08:00:00Z', final_asked_at: '2026-12-03T08:00:00Z' }), p: { ...prep, goodbyes: [{ party: 'witness:a1', at: '2026-12-01T08:00:00Z' }] } },
  parameters: env({ api: reads(nominated) }),
  render: (a) => <Farewell {...a} />,
};
export const OutcomeDeclined: Story = { args: { s: at('declined', { ended_note: 'She declined to open it.', ended_at: '2026-11-24T08:00:00Z' }) }, parameters: env({ api: reads(null) }), render: (a) => <Outcome {...a} /> };
export const OutcomeAwaitingNext: Story = { args: { s: at('awaiting_next', { nominee: 'a/mine', final: 'declined' }) }, parameters: env({ api: reads(null) }), render: (a) => <Outcome {...a} /> };
export const OutcomeArchiveLoading: Story = { args: { s: at('stopped', { stopped_stage: 'judging' }) }, parameters: env({ api: reads(null, prep, { successionArchive: PENDING }) }), render: (a) => <Outcome {...a} /> };
export const LogEmpty: Story = { args: { s: deciding }, parameters: env({ api: reads(deciding, prep, { successionLog: { log: [] } }) }), render: (a) => <Log {...a} /> };
export const LogLoading: Story = { args: { s: deciding }, parameters: env({ api: reads(deciding, prep, { successionLog: PENDING }) }), render: (a) => <Log {...a} /> };
export const HerSideNarrow: Story = { args: { s: deciding }, parameters: env({ api: reads(deciding), width: 'narrow' }), render: (a) => <Hers {...a} /> };
