import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { ScrollArea } from './ScrollArea';

// The one scroll container: a fade at an edge only while there is more past it.
interface Args {
  label: string;
  rows: number;
}

const meta: Meta<Args> = {
  title: 'Shell/ScrollArea',
  args: { label: 'Example', rows: 30 },
  render: ({ label, rows }) => (
    <div style={{ height: 240, display: 'flex', flexDirection: 'column' }}>
      <ScrollArea label={label}>
        {Array.from({ length: rows }, (_, i) => (
          <p key={i} style={{ margin: '8px 16px' }}>
            {i % 7 === 3 ? LONG : `Line ${i + 1}`}
          </p>
        ))}
      </ScrollArea>
    </div>
  ),
};
export default meta;
type Story = StoryObj<Args>;

/** More below than shows: the bottom fades. */
export const Overflowing: Story = {};

/** Everything fits: no fade. */
export const Fits: Story = { args: { rows: 2 } };
