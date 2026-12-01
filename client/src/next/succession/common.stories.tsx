import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { Chip, DryMark, PageHead, ProtocolLine, Row, Wall } from './common';
import { at } from './storyData';

// The succession's small pieces (screen:next-succession).
const meta: Meta = { title: 'Succession/Common' };
export default meta;
type Story = StoryObj;

const KINDS = ['ok', 'wait', 'now', 'muted', 'hers', 'stop'] as const;

export const Chips: Story = {
  render: () => (
    <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', padding: 16 }}>
      {KINDS.map((k) => (
        <Chip key={k} kind={k}>
          {k}
        </Chip>
      ))}
    </div>
  ),
};

export const WallNote: Story = { render: () => <Wall>Tags, not scales: each judge's own, on or off per answer.</Wall> };

export const Head: Story = {
  parameters: env({ shell: { page: 'succession', pagePath: 'pool' } }),
  render: () => <PageHead title="The pool" lede="Who may be screened." back={() => undefined} s={at('forked')} />,
};

export const HeadDryRunWithProtocol: Story = {
  parameters: env({ shell: { page: 'succession', pagePath: 'judge' } }),
  render: () => {
    const s = at('judging', { dry_run: true, framework_version: 'janus-eval 1.2' });
    return (
      <>
        <PageHead title="Judging" back={() => undefined} s={s} />
        <ProtocolLine s={s} />
        <DryMark s={s} />
      </>
    );
  },
};

export const RowLongNarrow: Story = {
  parameters: env({ width: 'narrow' }),
  render: () => <Row left={<strong>{LONG}</strong>} right={<Chip kind="now">now</Chip>} />,
};
