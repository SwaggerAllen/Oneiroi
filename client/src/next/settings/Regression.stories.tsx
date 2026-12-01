import type { Meta, StoryObj } from '@storybook/react-vite';
import { env } from '../../stories/env';
import { fail, PENDING } from '../../stories/mockApi';
import { Regression } from './Regression';
import { typicalApi } from './storyData';

const meta = { title: 'Settings/Regression', component: Regression } satisfies Meta<typeof Regression>;
export default meta;
type Story = StoryObj<typeof meta>;

export const Trials: Story = { parameters: env({ api: typicalApi }) };
/** `#/settings/regression/catalog` opens on the catalog. */
export const OpenOnCatalog: Story = { parameters: env({ api: typicalApi, shell: { page: 'regression', pagePath: 'catalog' } }) };
export const Empty: Story = { parameters: env({ api: { ...typicalApi, regressionTests: [], regressionRuns: [] } }) };
export const Loading: Story = { parameters: env({ api: { regressionTests: PENDING, regressionRuns: PENDING } }) };
export const Failed: Story = { parameters: env({ api: { regressionTests: fail(), regressionRuns: fail() } }) };
export const Narrow: Story = { parameters: env({ api: typicalApi, width: 'narrow' }) };
