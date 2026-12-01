import type { Meta, StoryObj } from '@storybook/react-vite';
import * as icons from './icons';

// Every icon the shell draws, in the current text colour.
const meta: Meta = { title: 'Shell/Icons' };
export default meta;

export const All: StoryObj = {
  render: () => (
    <div style={{ display: 'flex', flexWrap: 'wrap', gap: 16, padding: 16 }}>
      {Object.entries(icons).map(([name, Icon]) => (
        <figure key={name} style={{ margin: 0, display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 4, font: '11px monospace' }}>
          <Icon />
          {name}
        </figure>
      ))}
    </div>
  ),
};
