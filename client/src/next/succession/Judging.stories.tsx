import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { Counts, JudgeUnit, JudgingProgress, Ready, Results } from './Judging';
import { at, blind, reads, revealed } from './storyData';

// Judging (the Judging unit, Results and Ready boards): blind, revealed,
// and the panel's counts. The page shows each at its path; here the
// states the page does not.
const meta: Meta = { title: 'Succession/Judging' };
export default meta;
type Story = StoryObj;

const s = at('judging');
const shown = at('judging', { revealed_at: '2026-11-30T09:00:00Z' });
const back = () => undefined;

export const CountsLine: Story = { render: () => <Counts c={{ observed: 12, development: 3, anomaly: 1, non_answer: 2, favorites: 4 }} /> };

export const PanelProgress: Story = { parameters: env({ api: reads(s) }), render: () => <JudgingProgress /> };
export const PanelProgressLoading: Story = { parameters: env({ api: reads(s, undefined, { successionJudgingProgress: PENDING }) }), render: () => <JudgingProgress /> };

export const UnitBlind: Story = { parameters: env({ api: reads(s), shell: { page: 'succession', pagePath: 'judge/1' } }), render: () => <JudgeUnit s={s} p={undefined} back={back} question={1} /> };
export const UnitAllJudged: Story = {
  parameters: env({ api: reads(s, undefined, { judging: { judging: { ...revealed, revealed: false, ready_at: null } } }), shell: { page: 'succession', pagePath: 'judge' } }),
  render: () => <JudgeUnit s={s} p={undefined} back={back} question={null} />,
};
export const UnitEvidenceFailed: Story = {
  parameters: env({ api: reads(s, undefined, { judgingEvidence: fail(503, 'Her record could not be searched just now.') }), shell: { page: 'succession', pagePath: 'judge/1' } }),
  render: () => <JudgeUnit s={s} p={undefined} back={back} question={1} />,
};
export const UnitLongAnswerNarrow: Story = {
  parameters: env({
    api: reads(s, undefined, { judging: { judging: { ...blind, units: [{ ...blind.units[0], question_text: LONG, answers: blind.units[0].answers.map((a) => ({ ...a, content: `${LONG}\n\n${LONG}` })) }] } } }),
    shell: { page: 'succession', pagePath: 'judge/1' },
    width: 'narrow',
  }),
  render: () => <JudgeUnit s={s} p={undefined} back={back} question={1} />,
};
export const UnitLoading: Story = { parameters: env({ api: reads(s, undefined, { judging: PENDING }) }), render: () => <JudgeUnit s={s} p={undefined} back={back} question={null} /> };

export const ResultsNothingJudged: Story = { parameters: env({ api: reads(shown, undefined, { judging: { judging: { ...blind, revealed: true, counts: {} } } }) }), render: () => <Results s={shown} p={undefined} back={back} /> };
export const ReadyTypical: Story = { parameters: env({ api: reads(shown, undefined, { judging: { judging: revealed } }) }), render: () => <Ready s={shown} p={undefined} back={back} /> };
