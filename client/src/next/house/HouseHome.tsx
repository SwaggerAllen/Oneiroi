import { useLive } from '../live/context';
import { Shell } from '../shell/Shell';
import { useHouseTheme } from '../theme/useResidentTheme';
import { Charter } from './Charter';
import { HouseRecords } from './HouseRecords';
import { HouseTime } from './HouseTime';
import { Threads } from './Threads';

/**
 * The house as a subject (screen:next-house; the witness, 2026-11-16):
 * chosen from the residents' dropdown, the same shell and tabs, the soul
 * tab its charter. The house's own theme, nobody's in particular.
 */
export function HouseHome() {
  useHouseTheme();
  // The app's one socket (App's SignedIn): the Work page joins the
  // household's channel on it (sunna#87).
  const live = useLive();
  return (
    <Shell
      house
      residentId="house"
      residentName="The house"
      waiting={0}
      onReconnect={() => void live?.reconnect()}
      renderTab={(tab, path) => (tab === 'chat' ? <Threads /> : tab === 'time' ? <HouseTime /> : tab === 'records' ? <HouseRecords path={path} /> : <Charter />)}
    />
  );
}
