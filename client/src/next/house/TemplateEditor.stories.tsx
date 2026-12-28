import type { Meta, StoryObj } from '@storybook/react-vite';
import { env, HOUSE } from '../../stories/env';
import { pluggedOverview } from './pluginStoryData';
import { overview, queueApi } from './storyData';
import { TemplateActivity, TemplateEditor } from './TemplateEditor';

// A template's layers, and one of its activities, edited before saving.
const meta = { title: 'House/Template', component: TemplateEditor, args: { name: 'essay', overview } } satisfies Meta<typeof TemplateEditor>;
export default meta;
type Story = StoryObj<typeof meta>;

const parameters = env({ subject: HOUSE, api: queueApi, hash: '#/work/template/essay' });

export const Typical: Story = { parameters };
export const Unknown: Story = { args: { name: 'nothing-by-this-name' }, parameters };
export const Narrow: Story = { parameters: env({ subject: HOUSE, api: queueApi, width: 'narrow' }) };
export const Activity: Story = { parameters, render: (a) => <TemplateActivity name={a.name} at="2.1" overview={a.overview} /> };
export const NewActivity: Story = { parameters, render: (a) => <TemplateActivity name={a.name} at="new" overview={a.overview} /> };

// The house's essay behind a starter of that name: Reset to the starter shows the starter's layers.
const starter = { name: 'essay', title: 'An essay, reviewed twice', layers: [[{ name: 'Draft', type: 'draft', role: 'author', artifact: 'draft' }], [{ name: 'Review', type: 'review', role: 'peer', artifact: 'draft' }], [{ name: 'Final review', type: 'review', role: 'witness', artifact: 'draft' }]] };
export const BehindItsStarter: Story = { args: { overview: { ...overview, starters: [starter] } }, parameters };

// A step held by each resident, its plugin's settings and each resident's own (sunna/queue#36).
const settingsParameters = env({ subject: HOUSE, api: queueApi, hash: '#/work/template/house-checkin' });
export const StepSettings: Story = { args: { name: 'house-checkin', overview: pluggedOverview }, parameters: settingsParameters, render: (a) => <TemplateActivity name={a.name} at="2.1" overview={a.overview} /> };
export const StepSettingsAsResident: Story = {
  args: { name: 'house-checkin', overview: { ...pluggedOverview, me: 'resident:r1' } },
  parameters: settingsParameters,
  render: (a) => <TemplateActivity name={a.name} at="2.1" overview={a.overview} />,
};
