import type { Meta, StoryObj } from '@storybook/react-vite';
import { env, HOUSE } from '../../stories/env';
import { PENDING, fail } from '../../stories/mockApi';
import { closedTaskSessions, noSessionYetSessions, otherWitnessSessions, taskThreadRound, taskThreadWithWorker, escalatedTaskPage, householdRunsSet, oldServer, overview, pausedHere, prReviewDocContext, queueApi, rangeDiffTaskPage, records, resetTaskPage, resolveTaskPage, taskPage, taskPageQuestions, taskPageRunning, twoRuns, waitingOverview } from './storyData';
import { HouseWork } from './Work';

// Work, the house queue (#/work/…, client#30): each page is a path under
// it, set here as the store's pagePath, so every route has its story.
const meta = { title: 'House/Work', component: HouseWork } satisfies Meta<typeof HouseWork>;
export default meta;
type Story = StoryObj<typeof meta>;

const at = (pagePath: string, api = queueApi, width?: 'narrow') => env({ subject: HOUSE, api, width, hash: `#/work/${pagePath}` });

export const TaskList: Story = { parameters: at('') };
export const ATask: Story = { parameters: at('task/1') };
export const AProjectMoveRefused: Story = {
  parameters: at('task/1', {
    ...queueApi,
    queueTask: { ...taskPage, move_projects: ['ui'] },
    queueTaskProject: fail(422, 'Task #12 in ui already holds this slug.'),
  }),
};
export const AnUnfinishedIndexMove: Story = {
  parameters: at('task/1', {
    ...queueApi,
    queueTask: {
      ...taskPage,
      move_projects: [],
      task: { ...taskPage.task, index_doc: 'tasks/oneiroi/t1.md' },
      index_citation: 'house/rookery:doc/tasks/oneiroi/t1.md',
      unfinished_move: {
        id: 'm1', old_project: 'ui', new_project: 'oneiroi', old_path: 'tasks/ui/t1.md', new_path: 'tasks/oneiroi/t1.md',
        phase: 'record', since: '2026-11-30T10:00:00Z', actor: 'resident:r1', stopped: true, last_failure: 'The path history could not be written.',
      },
    },
  }, 'narrow'),
};
/** Work's header counts what waits on input beside triage, and the cards say on whom (client#61). */
export const WaitingOnInput: Story = { parameters: at('', { ...queueApi, queue: waitingOverview }) };
export const AnActivity: Story = { parameters: at('task/1/act/1.2') };
export const NewActivity: Story = { parameters: at('task/1/new') };
export const NewTask: Story = { parameters: at('new') };
// Who holds what (sunna#150): a template held by roles, each choice Automatic until changed.
const byRoles = {
  name: 'doc-to-pr',
  title: 'A document to a pull request',
  defined_at: '2026-12-01T10:00:00Z',
  layers: [
    [{ name: 'Draft the behavior proposal', type: 'draft', role: 'author', artifact: 'design' }],
    [{ name: 'Resident behavior review', type: 'review', role: 'peer', artifact: 'design' }],
    [{ name: 'Final behavior review', type: 'review', role: 'witness', artifact: 'design' }],
    [{ name: 'Implement with maintained docs', type: 'implement', role: 'builder', artifact: 'pr' }],
  ],
};
export const NewTaskWhoHoldsWhat: Story = { parameters: at('new', { ...queueApi, queue: { ...overview, me: 'resident:r1', templates: [byRoles, ...overview.templates] } }) };
export const ATemplate: Story = { parameters: at('template/essay') };
export const ATemplateActivity: Story = { parameters: at('template/essay/act/2.1') };
export const TheDocumentScreen: Story = { parameters: at('doc/house/rookery:doc/plans/week.md') };
export const AsAResident: Story = { parameters: at('', { ...queueApi, queue: { ...overview, me: 'resident:r1' } }) };
export const NothingQueued: Story = {
  parameters: at('', { ...queueApi, queue: { ...overview, tasks: [], templates: [] }, queueActivities: [], queueBacklog: { revision: "", entries: [], finished: [] } }),
};
// The household's M (sunna#179), set by its witness on the Work screen; a resident reads it.
export const HouseholdRunsSet: Story = { parameters: at('', { ...queueApi, queue: householdRunsSet }) };
export const HouseholdRunsAsResident: Story = { parameters: at('', { ...queueApi, queue: { ...householdRunsSet, me: 'resident:r1' } }) };
export const HouseholdRunsRefused: Story = { parameters: at('', { ...queueApi, setHouseholdRuns: fail(422, 'A household\'s M below its resident count: 2.') }) };
export const Paused: Story = { parameters: at('', { ...queueApi, queue: { ...overview, paused: true, paused_at: '2026-11-30T09:00:00Z' } }) };
export const Loading: Story = { parameters: at('', { queue: PENDING }) };
export const Unreadable: Story = { parameters: at('', { queue: fail(500, 'The house queue could not be read.') }) };
export const TaskListNarrow: Story = { parameters: at('', queueApi, 'narrow') };
// Backlog's filters in the query (the witness, 2026-12-11), so Backlog left and come back to keeps them.
export const TaskListMineFiltered: Story = { parameters: at('?who=witness%3Aa1&project=oneiroi') };
// Her line holding two runs (sunna#169): the task page names the run that holds its step by its title.
export const ATaskTwoRunsLive: Story = { parameters: at('task/1', { ...queueApi, queueTask: taskPageRunning, work: twoRuns }) };
export const ATaskItsRunPausedStale: Story = { parameters: at('task/1', { ...queueApi, queueTask: taskPageRunning, work: pausedHere }) };
// A server from before task 27: its one run from `running_*`.
export const ATaskOldServer: Story = { parameters: at('task/1', { ...queueApi, queueTask: taskPageRunning, work: oldServer }) };

// Resolve conflicts, the merge pass and the reset buttons (task #56: sunna#198 to #207).
const t56 = (page: typeof resolveTaskPage, extra = {}) => ({ ...queueApi, queueTask: page, ...extra });
export const ATaskInTheMergePass: Story = { parameters: at('task/1', t56(resolveTaskPage)) };
export const ResolveConflicts: Story = { parameters: at('task/1/act/1.2', t56(resolveTaskPage)) };
export const AReviewByTheRangeDiff: Story = { parameters: at('task/1/act/1.4', t56(rangeDiffTaskPage)) };
export const ATaskEscalated: Story = { parameters: at('task/1', t56(escalatedTaskPage)) };
export const ATaskAfterADocumentReset: Story = { parameters: at('task/1', t56(resetTaskPage)) };
export const AQuestionTheResetWithdrew: Story = { parameters: at('task/1/act/1.2/q1', t56(resetTaskPage)) };
export const ThePrReviewOnTheDocumentScreen: Story = { parameters: at('doc/github:pr/236', t56(rangeDiffTaskPage, { documentContext: prReviewDocContext })) };
export const ACancelledStep: Story = { parameters: at('task/1/act/1.2', t56(resetTaskPage)) };
export const ATaskResetRefused: Story = { parameters: at('task/1', t56(resolveTaskPage, { queueResetTemplate: fail(422, '1.1 done: the task has started, so it is not reset onto the current template.') })) };
// A task opened from no template (the witness, 2026-12-11): its template reset waits until a house template is chosen.
export const ATaskResetFromNoTemplate: Story = { parameters: at('task/1', t56({ ...resolveTaskPage, task: { ...resolveTaskPage.task, template: null, template_version: null } })) };
export const ATaskResetAsAResident: Story = { parameters: at('task/1', t56(resolveTaskPage, { queue: { ...overview, me: 'resident:r1' } })) };

// Work's tabs (client#33 to #35): each a page under Work with its filters in the query.
export const Chat: Story = { parameters: at('chat') };
export const ChatOneTask: Story = { parameters: at('chat?task=1') };
export const ChatUnreadOnly: Story = { parameters: at('chat?unread=1') };
export const ChatATaskThread: Story = { parameters: at('chat/threads/work-task-1') };
// A round running in the task's thread (seshat/turns#2): the line over the composer, and the witness's stop.
export const ChatATaskThreadRound: Story = { parameters: at('chat/threads/work-task-1', { ...queueApi, householdTaskRounds: taskThreadRound }) };
export const ChatNarrow: Story = { parameters: at('chat', queueApi, 'narrow') };
// A task's sessions (client#43): Lily's open to Andrew with the box, Scarlett's locked, and Lily's coder's worker.
export const ChatAResidentSession: Story = { parameters: at('chat/session/1/r1') };
export const ChatAResidentSessionNarrow: Story = { parameters: at('chat/session/1/r1', queueApi, 'narrow') };
export const ChatALockedSession: Story = { parameters: at('chat/session/1/r2') };
export const ChatAClosedTaskSession: Story = { parameters: at('chat/session/1/r1', { ...queueApi, householdTaskSessions: closedTaskSessions }) };
export const ChatAnotherWitnessSession: Story = { parameters: at('chat/session/1/r1', { ...queueApi, householdTaskSessions: otherWitnessSessions }) };
/** Her yes given and no session yet (sunna/work#5): "no session yet" with the box; his first message opens hers. */
export const ChatNoSessionYet: Story = { parameters: at('chat/session/1/r1', { ...queueApi, householdTaskSessions: noSessionYetSessions, householdTaskSessionOpen: { key: 'work-1-r1' } }) };
/** No yes and no session: "no session yet", and no box. */
export const ChatNoSessionNotAgreed: Story = { parameters: at('chat/session/1/r2', { ...queueApi, householdTaskSessions: noSessionYetSessions }) };
export const ChatTheWorker: Story = { parameters: at('chat/session/1/worker', { ...queueApi, householdRead: (path: string) => (path === 'threads/work-task-1' ? taskThreadWithWorker : { ...taskThreadWithWorker, path, replies: [] }) }) };
export const Questions: Story = { parameters: at('questions') };
export const QuestionsAnswered: Story = { parameters: at('questions?state=answered') };
export const QuestionsOneTask: Story = { parameters: at('questions?task=1') };
export const QuestionsWithdrawn: Story = { parameters: at('questions?state=withdrawn') };
export const QuestionsSuperseded: Story = { parameters: at('questions?state=superseded') };

// Questions as their own object (sunna#197): beside their steps on the task page, a removed step's kept; a step held by its own open question; a question's own page.
const withQuestions = { ...queueApi, queueTask: taskPageQuestions };
export const ATaskWithQuestions: Story = { parameters: at('task/1', withQuestions) };
export const AStepHeldByItsQuestion: Story = { parameters: at('task/1/act/1.2', withQuestions) };
export const AQuestionToAnswer: Story = { parameters: at('task/1/act/1.2/q1', withQuestions) };
export const AQuestionAsItsAsker: Story = { parameters: at('task/1/act/1.2/q1', { ...withQuestions, queue: { ...overview, me: 'resident:r1' } }) };
export const AQuestionAnswered: Story = { parameters: at('task/1/act/1.1/q1', withQuestions) };
// A migrated question opened by its old id, its lean not recorded.
export const AQuestionByItsOldId: Story = { parameters: at('task/1/act/1.5', withQuestions) };
export const AQuestionSuperseded: Story = { parameters: at('task/1/act/1.1/q3', withQuestions) };
export const Records: Story = { parameters: at('records') };
// Scoped to one task (the picker, or the task page's Records link): its moves, for one who may make them.
export const RecordsOneTask: Story = { parameters: at('records?task=1') };
export const RecordsOneTaskNoMoves: Story = { parameters: at('records?task=1', { ...queueApi, queueRecords: { tasks: records.tasks.map((t) => ({ ...t, may_move: false })) } }) };
export const RecordsMine: Story = { parameters: at(`records?who=${encodeURIComponent('witness:a1')}`) };
export const RecordsNarrow: Story = { parameters: at('records?task=1', queueApi, 'narrow') };
