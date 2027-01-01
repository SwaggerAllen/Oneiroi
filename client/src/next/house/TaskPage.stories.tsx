import type { Meta, StoryObj } from '@storybook/react-vite';
import type { QueueResetSeen, QueueTaskPage } from '../../api/types';
import { LONG } from '../../stories/data';
import { env, HOUSE } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { ActivityPage, NewActivityPage, TaskPage } from './TaskPage';
import {
  blockedOverview,
  checkinWitness,
  coderReadyWitness,
  coderTaskPage,
  completeOther,
  completeWitness,
  escalatedTaskPage,
  heldByQuestionPage,
  heldReviewPage,
  holderActivePage,
  holderReadyPage,
  listeningPage,
  markedAnswerer,
  markedHolder,
  noListPage,
  noPrWitness,
  othersStepPage,
  outOfRunsHers,
  outOfRunsWitness,
  overview,
  overviewAs,
  queueApi,
  rangeDiffTaskPage,
  resetTaskPage,
  resolveTaskPage,
  taskPage,
  tenLayerPage,
  waivedTaskPage,
  witnessOnTheirsPage,
} from './storyData';

// A task's page, an activity's, and a new activity's.
const names = { 'witness:a1': 'you', 'resident:r1': 'Lily', 'resident:r2': 'Scarlett' };
const meta = { title: 'House/Task', component: TaskPage, args: { number: 1, names, overview } } satisfies Meta<typeof TaskPage>;
export default meta;
type Story = StoryObj<typeof meta>;

const on = (api = queueApi, width?: 'narrow') => env({ subject: HOUSE, api, width, hash: '#/work/task/1' });

export const Typical: Story = { parameters: on() };
export const Complete: Story = { parameters: on({ ...queueApi, queueTask: completeWitness }) };
export const Loading: Story = { parameters: on({ queueTask: PENDING }) };
export const Unreadable: Story = { parameters: on({ queueTask: fail(404, 'No such task.') }) };
export const LongNarrow: Story = {
  parameters: on({ ...queueApi, queueTask: { ...taskPage, task: { ...taskPage.task, title: LONG.slice(0, 140), outcome: LONG } } }, 'narrow'),
};

export const Activity: Story = { parameters: on(), render: (a) => <ActivityPage {...a} actId="1.2" /> };

// Waiting on another task (client#90): the banner in the server's words, on the task's page and its activity's.
const blockedPage = { ...taskPage, task: { ...taskPage.task, blocked: blockedOverview.tasks[0].blocked }, waits_on: [{ number: 7, title: 'The weir', reason: 'needs its numbers' }] };
export const Blocked: Story = { parameters: on({ ...queueApi, queueTask: blockedPage }) };
export const BlockedActivity: Story = { parameters: on({ ...queueApi, queueTask: blockedPage }), render: (a) => <ActivityPage {...a} actId="1.2" /> };
export const NewActivity: Story = { parameters: on(), render: (a) => <NewActivityPage {...a} /> };

// A review waived under a standing waiver (sunna#180, #181), and a merge's review the platform holds (sunna#182).
export const Waived: Story = { parameters: on({ ...queueApi, queueTask: waivedTaskPage }) };
export const WaivedActivity: Story = { parameters: on({ ...queueApi, queueTask: waivedTaskPage }), render: (a) => <ActivityPage {...a} actId="1.2" /> };
export const MergeHeld: Story = { parameters: on({ ...queueApi, queueTask: waivedTaskPage }), render: (a) => <ActivityPage {...a} actId="1.3" /> };

// Resolve conflicts, the merge pass and the reset buttons (task #56: sunna#198 to #207).
export const MergePass: Story = { parameters: on({ ...queueApi, queueTask: resolveTaskPage }) };
export const MergePassNarrow: Story = { parameters: on({ ...queueApi, queueTask: resolveTaskPage }, 'narrow') };
export const Escalated: Story = { parameters: on({ ...queueApi, queueTask: escalatedTaskPage }) };
export const ResolveConflictsStep: Story = { parameters: on({ ...queueApi, queueTask: resolveTaskPage }), render: (a) => <ActivityPage {...a} actId="1.2" /> };
export const RangeDiffReview: Story = { parameters: on({ ...queueApi, queueTask: rangeDiffTaskPage }), render: (a) => <ActivityPage {...a} actId="1.4" /> };
export const AfterDocumentReset: Story = { parameters: on({ ...queueApi, queueTask: resetTaskPage }) };
export const CancelledStep: Story = { parameters: on({ ...queueApi, queueTask: resetTaskPage }), render: (a) => <ActivityPage {...a} actId="1.2" /> };
export const ResetRefused: Story = { parameters: on({ ...queueApi, queueTask: resolveTaskPage, queueResetTemplate: fail(422, '1.1 done: the task has started, so it is not reset onto the current template.') }) };

// Reset onto another template (sunna#205, amended; the witness, 2026-12-11): the list of the house's templates beside the button.
const moreTemplates = { ...overview, templates: [...overview.templates, { name: 'doc-to-pr', title: 'A document to a pull request', defined_at: '2026-12-01T10:00:00Z', layers: [] }, { name: 'spec', title: 'A spec', defined_at: '2026-12-02T10:00:00Z', layers: [] }] };
const noTemplate = { ...resolveTaskPage, task: { ...resolveTaskPage.task, template: null, template_version: null } };
export const ResetTemplateChoices: Story = { args: { overview: moreTemplates }, parameters: on({ ...queueApi, queue: moreTemplates, queueTask: resolveTaskPage }) };
export const ResetFromNoTemplate: Story = { args: { overview: moreTemplates }, parameters: on({ ...queueApi, queue: moreTemplates, queueTask: noTemplate }) };
export const ResetOntoRefused: Story = {
  args: { overview: moreTemplates },
  parameters: on({ ...queueApi, queue: moreTemplates, queueTask: noTemplate, queueResetTemplate: fail(422, 'the house has no template named spec: it was removed after this page was read.') }),
};
// The server's `template_before` (sunna#205, amended) names the template the task had before.
const ontoEssay: QueueResetSeen = { ...resetTaskPage.resets[0], kind: 'template', template: 'essay', template_before: 'doc-to-pr', version_before: 3, version_after: 1, reason: 'opened by hand; onto the essay flow' };
export const AfterResetOntoAnotherTemplate: Story = { parameters: on({ ...queueApi, queueTask: { ...resetTaskPage, resets: [...resetTaskPage.resets, ontoEssay] } }) };

// Her coder on the steps (sunna#218, #219): a bound step with two delegated runs, and a step her primary's limit blocked.
export const CoderSteps: Story = { parameters: on({ ...queueApi, queueTask: coderTaskPage }) };
export const CoderStepDelegated: Story = { parameters: on({ ...queueApi, queueTask: coderTaskPage }), render: (a) => <ActivityPage {...a} actId="1.2" /> };
export const CoderStepLimited: Story = { parameters: on({ ...queueApi, queueTask: coderTaskPage }), render: (a) => <ActivityPage {...a} actId="1.3" /> };
export const CoderStepsNarrow: Story = { parameters: on({ ...queueApi, queueTask: coderTaskPage }, 'narrow'), render: (a) => <ActivityPage {...a} actId="1.2" /> };

// The task page above the fold (task #198, client#85, client#53): the mock's order, and each page's actions the server's list for its viewer.
const as = (me: string, page: QueueTaskPage, width?: 'narrow'): Story => ({ args: { overview: overviewAs(me), number: page.task.number }, parameters: on({ ...queueApi, queue: overviewAs(me), queueTask: page }, width) });
const asActivity = (me: string, page: QueueTaskPage, actId: string): Story => ({ ...as(me, page), render: (a) => <ActivityPage {...a} actId={actId} /> });

export const HolderReady: Story = as('resident:r1', holderReadyPage);
export const HolderReadyPhone: Story = as('resident:r1', holderReadyPage, 'narrow');
export const HolderActive: Story = as('resident:r1', holderActivePage);
export const HeldByQuestion: Story = as('resident:r1', heldByQuestionPage);
export const SomeoneElsesStep: Story = as('resident:r2', othersStepPage);
export const WitnessOnHers: Story = as('witness:a1', witnessOnTheirsPage);
export const CoderStepReady: Story = as('witness:a1', coderReadyWitness);
export const ReviewHeld: Story = as('witness:a1', heldReviewPage);
export const MergeReviewNoPr: Story = as('witness:a1', noPrWitness);
export const MarkedHolder: Story = as('resident:r1', markedHolder);
export const MarkedAnswerer: Story = as('witness:a1', markedAnswerer);
export const OutOfRunsHers: Story = as('resident:r1', outOfRunsHers);
export const OutOfRunsWitness: Story = as('witness:a1', outOfRunsWitness);
export const Listening: Story = as('resident:r1', listeningPage);
export const CompleteMember: Story = as('resident:r2', completeOther);
export const CheckIn: Story = as('witness:a1', checkinWitness);
export const TenLayers: Story = as('witness:a1', tenLayerPage);
export const TenLayersPhone: Story = as('witness:a1', tenLayerPage, 'narrow');
export const NoList: Story = as('witness:a1', noListPage);
export const HolderActiveActivity: Story = asActivity('resident:r1', holderActivePage, '1.2');
export const HeldByQuestionActivity: Story = asActivity('resident:r1', heldByQuestionPage, '1.2');
export const SomeoneElsesStepActivity: Story = asActivity('resident:r2', othersStepPage, '1.2');
export const NoListActivity: Story = asActivity('witness:a1', noListPage, '1.2');
