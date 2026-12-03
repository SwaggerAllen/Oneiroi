import type { Meta, StoryObj } from '@storybook/react-vite';
import { LONG } from '../../stories/data';
import { env } from '../../stories/env';
import { Chip, DryMark, Fold, PageHead, PageNav, ProtocolLine, Row, Surface, Wall } from './common';
import { at, reads } from './storyData';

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
  render: () => <PageHead title="The pool" about="The models that will be screened. You set a price limit first." />,
};

export const HeadDryRunWithProtocol: Story = {
  render: () => {
    const s = at('judging', { dry_run: true, framework_version: 'janus-eval 1.2' });
    return (
      <>
        <PageHead title="Judging" kicker="Step 6" />
        <ProtocolLine s={s} />
        <DryMark s={s} />
      </>
    );
  },
};

// Back and Next (client#19): a step reached, and one not yet.
export const BarOnAStep: Story = { parameters: env({ api: reads(at('forked')), shell: { page: 'succession', pagePath: 'pool' } }), render: () => <PageNav s={at('forked')} /> };
export const BarNextGreyed: Story = { parameters: env({ api: reads(at('forked')), shell: { page: 'succession', pagePath: 'c0' } }), render: () => <PageNav s={at('forked')} /> };
export const BarAbout: Story = { parameters: env({ api: reads(at('forked')), shell: { page: 'succession', pagePath: '' } }), render: () => <PageNav s={at('forked')} /> };

export const SurfaceAndFolds: Story = {
  render: () => (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 16, padding: 16 }}>
      <Surface title="Your price limit" chip={<Chip kind="wait">Needs you</Chip>}>
        <p>Per million tokens.</p>
      </Surface>
      <Fold title="The pool" count="3 of 5" chip={<Chip kind="stop">1 failed</Chip>} open>
        <p>Three models.</p>
      </Fold>
      <Fold title="Judges ready for the freeze" count="1 of 3" needs>
        <p>Marks.</p>
      </Fold>
      <Fold title={LONG}>
        <p>Long title.</p>
      </Fold>
    </div>
  ),
};

export const RowLongNarrow: Story = {
  parameters: env({ width: 'narrow' }),
  render: () => <Row left={<strong>{LONG}</strong>} right={<Chip kind="now">now</Chip>} />,
};
