import { ScrollArea } from '../shell/ScrollArea';
import type { SettingsSection } from '../state/routes';
import { useSubject } from '../state/resident';
import { Backups } from './Backups';
import { Connections } from './Connections';
import { Discard } from './Discard';
import { Kinds } from './Kinds';
import { Ledger } from './Ledger';
import { Notifications } from './Notifications';
import { Presence } from './Presence';
import { Regression } from './Regression';
import * as css from './settings.css';
import { HouseWork } from '../house/Work';
import { SuccessionPage } from '../succession/Succession';
import { useLocation } from 'react-router';
import { barKey, usePagePath } from '../state/nav';
import { isBacklogPath, WORK_BAR } from '../house/workRoutes';

const TITLES: Record<SettingsSection, string> = {
  ledger: 'Ledger',
  kinds: 'Kinds and routes',
  connections: 'Profiles, keys and connections',
  notifications: 'Notifications',
  regression: 'Regression',
  queue: 'Work',
  backups: 'Backups, imports and reports',
  presence: 'Substack presence',
  delete: 'Delete this resident',
  succession: 'Succession',
};

/**
 * A settings section as its own page over the tabs (screens/next-settings.md),
 * at `#/settings/<section>`: the header and tab bar stay, the tabs stay
 * mounted underneath, and Back returns to the tab as it was.
 */
export function SettingsPage({ section, onBack }: { section: SettingsSection; onBack: () => void }) {
  const { id, name } = useSubject();
  // The house queue draws its own heads (screen:next-house): its list says Work, and each page under it has its own way back.
  const pagePath = usePagePath();
  const { search } = useLocation();
  // Work is a subject, left by the subject menu: no Back at its top either.
  const inQueue = section === 'queue';
  const lede: Record<SettingsSection, string> = {
    ledger: `What ${name} may spend, by purpose, and what has been spent.`,
    kinds: `The kinds of document ${name}'s records hold, and every way into or out of her house.`,
    connections: `Your key, what holds a token for ${name}, and where the reader may go.`,
    notifications: `Whether ${name} can reach you on this device.`,
    regression: `Trying models as ${name}: trials, runs graded blind, and the chat model.`,
    queue: 'The house queue: what waits on you, and on everyone, across the house.',
    backups: `Where ${name}'s records are pushed each night, conversations brought from ChatGPT, and the report ladder.`,
    presence: `${name} reading the community you follow, and what that earned, waiting on your word before it goes out as Allen Strut.`,
    delete: `Only before ${name}'s first conversation with you.`,
    succession: `${name}'s succession.`,
  };
  // Her succession frames itself (client#19): Back and Next fixed under the header, its page scrolling under them.
  if (section === 'succession') return <SuccessionPage />;
  // Work's Chat frames itself as the house's does (client#34): its threads scroll over a composer fixed at the foot.
  if (inQueue && pagePath.split('/')[0] === 'chat') return <HouseWork />;
  // Keep the row mounted across Backlog tabs so keyboard focus stays on
  // the selected tab. A new path starts at the top, a filter change stays
  // put, and Work's bar restores the position saved for the full address.
  const backlog = inQueue && isBacklogPath(pagePath);
  const pageKey = backlog ? '' : pagePath;
  return (
    <ScrollArea
      key={`${section}/${pageKey}`}
      label={TITLES[section]}
      resetOn={backlog ? pagePath : undefined}
      keep={inQueue ? barKey(WORK_BAR, `${pagePath}${search}`) : null}
    >
      <div className={backlog ? css.backlogPage : css.page}>
        {!inQueue && (
          <button type="button" className={css.back} onClick={onBack}>
            ‹ Back
          </button>
        )}
        {!inQueue && <h1 className={css.title}>{TITLES[section]}</h1>}
        {!inQueue && <p className={css.lede}>{lede[section]}</p>}
        {section === 'ledger' && <Ledger />}
        {section === 'kinds' && <Kinds />}
        {section === 'connections' && <Connections />}
        {section === 'notifications' && <Notifications />}
        {section === 'regression' && <Regression />}
        {section === 'queue' && <HouseWork />}
        {section === 'backups' && <Backups />}
        {section === 'presence' && <Presence />}
        {section === 'delete' && <Discard id={id} name={name} onGone={onBack} />}
      </div>
    </ScrollArea>
  );
}
