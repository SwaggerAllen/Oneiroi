import type { Meta, StoryObj } from '@storybook/react-vite';
import { env, HOUSE } from '../../stories/env';
import { overview, queueApi } from './storyData';
import { TemplateActivity, TemplateEditor } from './TemplateEditor';

// A template's layers, and one of its activities, edited before saving.
const meta = { title: 'House/Template', component: TemplateEditor, args: { name: 'essay', overview } } satisfies Meta<typeof TemplateEditor>;
export default meta;
type Story = StoryObj<typeof meta>;

const parameters = env({ subject: HOUSE, api: queueApi, shell: { page: 'queue', pagePath: 'template/essay' } });

export const Typical: Story = { parameters };
export const Unknown: Story = { args: { name: 'nothing-by-this-name' }, parameters };
export const Narrow: Story = { parameters: env({ subject: HOUSE, api: queueApi, width: 'narrow' }) };
export const Activity: Story = { parameters, render: (a) => <TemplateActivity name={a.name} at="2.1" overview={a.overview} /> };
export const NewActivity: Story = { parameters, render: (a) => <TemplateActivity name={a.name} at="new" overview={a.overview} /> };
