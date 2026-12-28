import { useQuery } from '@tanstack/react-query';
import { api } from '../../api/client';
import { meKey } from '../state/keys';
import { isServer } from './citation';

/** The account as Boot reads it: every screen under it reads the same cache. */
export const useMe = () => useQuery({ queryKey: meKey(), queryFn: api.me, retry: false });

/**
 * This server's name as citations spell it (gaia#88, client#46), read
 * from the account; null while the server serves none, or while the
 * account is still being read. Every chip link and the picker take it
 * from here, so a citation naming this server links as its short form.
 */
export function useServerName(): string | null {
  const server = useMe().data?.server;
  return isServer(server) ? (server as string) : null;
}
