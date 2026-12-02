import { useSubject } from '../state/resident';
import { useAction } from '../state/useAction';
import { settingsKey } from './keys';

/**
 * One action at a time on a settings card: `useAction` with the
 * resident's settings read again after every act.
 */
export function useAct() {
  const { id } = useSubject();
  return useAction(settingsKey(id));
}
