import { isFailure } from './shell/failures';
import { QueryClientProvider, useQuery } from '@tanstack/react-query';
import { useEffect, useMemo, useState } from 'react';
import { createHashRouter, Navigate, Outlet, RouterProvider, useLocation, useNavigate, useParams, type RouteObject } from 'react-router';
import { api, RequestFailed } from '../api/client';
import type { Resident } from '../api/types';
import { Live } from './live/live';
import { ChatTab } from './chat/ChatTab';
import { Operator } from './operator/Operator';
import { useNotificationsAsk } from './shell/notifications';
import { RecordsTab } from './records/RecordsTab';
import { SoulTab } from './soul/SoulTab';
import { TimeTab } from './time/TimeTab';
import { Shell } from './shell/Shell';
import * as css from './shell/shell.css';
import { HOUSE_SUBJECT, SubjectContext, WORK_SUBJECT, type Subject } from './state/resident';
import { HouseHome } from './house/HouseHome';
import { useMyHouseLive } from './house/workRoutes';
import { LiveContext, useLive } from './live/context';
import { useGenerationWatcher } from './live/generations';
import { Theme } from './theme/Theme';
import { Auth } from './onboarding/Auth';
import { Creation } from './onboarding/Creation';
import { Landing } from './onboarding/Landing';
import { HourPage } from './hour/HourPage';
import { useOperatorQueue } from './shell/operatorQueue';
import { useShell } from './state/store';
import { useHouseTheme, useResidentTheme } from './theme/useResidentTheme';
import { useSubjectChoice } from './state/subject';
import { queries } from './state/queries';
import { meKey, residentKey, residentsKey } from './state/keys';
import { usePlace, useTrackLocation } from './state/nav';
import { homePath, legacyPath, rootOf } from './state/routes';

/**
 * The app's routes (client#30): the address is where you are, and each
 * workspace's layout owns who it is (her theme and header, the house's,
 * Work's). `state/routes.ts` has the shapes; anything else is an old
 * address, sent on (`ToLegacy`).
 */
const appRoutes: RouteObject[] = [
  // The public hour (apsu#29) is anyone's, signed in or not.
  { path: '/hour', element: <HourPage /> },
  {
    path: '/',
    element: <Boot />,
    children: [
      { index: true, element: <ToHome /> },
      // Her tabs, her succession and the settings pages share one layout, so her tabs stay mounted under a page.
      {
        element: <ResidentLayout />,
        children: [
          { path: 'r/:slug/succession/*', element: null },
          { path: 'r/:slug/:tab/*', element: null },
          { path: 'settings/:section/*', element: null },
        ],
      },
      { path: 'settings/queue/*', element: <ToLegacy /> },
      { path: 'settings/work/*', element: <ToLegacy /> },
      { path: 'settings/succession/*', element: <ToLegacy /> },
      { path: 'house/:tab/*', element: <HouseLayout /> },
      { path: 'work/*', element: <WorkLayout /> },
      // `#/operator` is its own shell (ui-structures.md D).
      { path: 'operator/*', element: <OperatorLayout /> },
      { path: '*', element: <ToLegacy /> },
    ],
  },
];

export function App() {
  const [router] = useState(() => createHashRouter(appRoutes));
  return (
    <QueryClientProvider client={queries}>
      <ShellTheme>
        <RouterProvider router={router} />
      </ShellTheme>
    </QueryClientProvider>
  );
}

/** The theme on screen is the store's seeds, which the workspace's layout sets: hers, or the house's. */
function ShellTheme({ children }: { children: React.ReactNode }) {
  const seeds = useShell((s) => s.seeds);
  return <Theme seeds={seeds}>{children}</Theme>;
}

function Splash() {
  return (
    <div className={css.splash} role="status" aria-label="Loading">
      <div className={css.splashMark} />
    </div>
  );
}

const awakeOf = (list: Resident[]) => list.filter((r) => r.state !== 'forming');

/** The residents, as Boot read them: every layout under it reads the same cache. */
function useResidents(): Resident[] {
  return useQuery({ queryKey: residentsKey(), queryFn: api.residents }).data ?? [];
}

/** Sign-in, the creation flow, then the workspace the address names, all under the one socket. */
export function Boot() {
  useTrackLocation();
  const location = useLocation();
  const me = useQuery({ queryKey: meKey(), queryFn: api.me, retry: false });
  const residents = useQuery({ queryKey: residentsKey(), queryFn: api.residents, enabled: me.isSuccess });
  const waking = useSubjectChoice((s) => s.waking);
  const [door, setDoor] = useState<'landing' | 'new' | 'in'>(() => (location.pathname === '/welcome' ? 'in' : 'landing'));

  if (me.isPending) return <Splash />;
  if (me.error instanceof RequestFailed && me.error.status === 401) {
    // Signed out: the landing page, then Welcome in (ui-build.md P6).
    if (door === 'landing') return <Landing onInvite={() => setDoor('new')} onSignIn={() => setDoor('in')} />;
    return (
      <Auth
        start={door}
        onBack={() => setDoor('landing')}
        onIn={() => {
          void me.refetch();
          void residents.refetch();
        }}
      />
    );
  }
  if (residents.isPending) return <Splash />;
  const list = residents.data ?? [];
  // A resident still forming (agathos-daimon#46) is not a house yet: the
  // creation flow picks up where it was left.
  const awake = awakeOf(list);
  const ids = awake.map((r) => r.id);
  const creating = awake.length === 0 || waking;
  return <SignedIn ids={ids}>{creating ? <Creating resume={waking ? undefined : list.find((r) => r.state === 'forming')} /> : <Outlet />}</SignedIn>;
}

/** The creation flow: someone new, or one still forming; it ends on her chat. */
function Creating({ resume }: { resume?: Resident }) {
  const navigate = useNavigate();
  const residents = useQuery({ queryKey: residentsKey(), queryFn: api.residents });
  const waking = useSubjectChoice((s) => s.waking);
  const setWaking = useSubjectChoice((s) => s.setWaking);
  const awake = awakeOf(residents.data ?? []);
  const elsewhere = awake.find((r) => r.id !== resume?.id);
  return (
    <Creation
      key={resume?.id ?? 'new'}
      resume={resume}
      onWoken={(id) => {
        void residents.refetch().then((r) => {
          setWaking(false);
          const woken = r.data?.find((x) => x.id === id);
          if (woken) void navigate(rootOf({ kind: 'resident', slug: woken.slug }));
        });
      }}
      onCancel={waking && awake.length > 0 ? () => setWaking(false) : undefined}
      onLeave={
        elsewhere
          ? () => {
              setWaking(false);
              void navigate(rootOf({ kind: 'resident', slug: elsewhere.slug }));
            }
          : undefined
      }
    />
  );
}

/** An empty address: the last subject's root. */
function ToHome() {
  const last = useSubjectChoice((s) => s.id);
  const awake = awakeOf(useResidents());
  return <Navigate to={homePath(last, awake)} replace />;
}

/** An old or unknown address, sent where it means now (`legacyPath`). */
function ToLegacy() {
  const { pathname } = useLocation();
  const last = useSubjectChoice((s) => s.id);
  const lastResident = useSubjectChoice((s) => s.resident);
  const awake = awakeOf(useResidents());
  const her = awake.find((r) => r.id === lastResident) ?? awake[0];
  return <Navigate to={legacyPath(pathname, { resident: her?.slug ?? null, home: homePath(last, awake) })} replace />;
}

/**
 * A resident's workspace (client#30): `:slug` resolved to her, her theme
 * and her header, her tabs and her succession; a settings page sits over
 * the last resident's tabs. Keyed by her, so nothing of another stays.
 */
function ResidentLayout() {
  const { slug } = useParams();
  const place = usePlace();
  const list = useResidents();
  const lastResident = useSubjectChoice((s) => s.resident);
  const remember = useSubjectChoice((s) => s.remember);
  const awake = awakeOf(list);
  const r = slug !== undefined ? list.find((x) => x.slug === slug) : (awake.find((x) => x.id === lastResident) ?? awake[0]);
  const id = r?.id;
  useEffect(() => {
    if (id && slug !== undefined) remember(id, true);
  }, [id, slug, remember]);
  const subject = useMemo<Subject | null>(() => (r ? { id: r.id, slug: r.slug, name: r.name } : null), [r]);
  if (!r || !subject) return <ToHome />;
  if (!place) return <ToLegacy />;
  if (r.state === 'forming') return <Creating resume={r} />;
  return (
    <SubjectContext.Provider value={subject}>
      <Home key={r.id} residentId={r.id} residentName={r.name} />
    </SubjectContext.Provider>
  );
}

const HOUSE: Subject = { id: HOUSE_SUBJECT, slug: HOUSE_SUBJECT, name: 'The house', kind: 'house' };
const WORK: Subject = { id: WORK_SUBJECT, slug: WORK_SUBJECT, name: 'Work', kind: 'work' };

/** The house (screen:next-house) as a workspace: its own theme, header and tabs. */
function HouseLayout() {
  const place = usePlace();
  const remember = useSubjectChoice((s) => s.remember);
  useEffect(() => remember(HOUSE_SUBJECT), [remember]);
  if (!place) return <ToLegacy />;
  return (
    <SubjectContext.Provider value={HOUSE}>
      <HouseHome />
    </SubjectContext.Provider>
  );
}

/** Work, the house queue (the witness, 2026-11-23: a subject of its own): the house's theme, its own header, no tabs. */
export function WorkHome() {
  useHouseTheme();
  const live = useLive();
  return <Shell residentId={WORK_SUBJECT} residentName="Work" waiting={0} onReconnect={() => void live?.reconnect()} />;
}

function WorkLayout() {
  const remember = useSubjectChoice((s) => s.remember);
  useEffect(() => remember(WORK_SUBJECT), [remember]);
  return (
    <SubjectContext.Provider value={WORK}>
      <WorkHome />
    </SubjectContext.Provider>
  );
}

/** The operator's shell, over the last resident (its heartbeats are hers). */
function OperatorLayout() {
  const lastResident = useSubjectChoice((s) => s.resident);
  const awake = awakeOf(useResidents());
  const r = awake.find((x) => x.id === lastResident) ?? awake[0];
  const subject = useMemo<Subject>(() => (r ? { id: r.id, slug: r.slug, name: r.name } : { id: '', slug: '', name: '' }), [r]);
  return (
    <SubjectContext.Provider value={subject}>
      <Operator />
    </SubjectContext.Provider>
  );
}

/**
 * The signed-in app's one socket (2026-11-23), above every workspace, so
 * switching workspaces never closes it: the resident's notices move with
 * the subject, and the watcher keeps every resident's main chat joined,
 * so what is generating goes on updating wherever you are.
 */
function SignedIn({ ids, children }: { ids: string[]; children: React.ReactNode }) {
  const live = useMemo(() => new Live(queries), []);
  useEffect(() => {
    void live.start();
    return () => live.stop();
  }, [live]);
  useGenerationWatcher(live, ids);
  return <LiveContext.Provider value={live}>{children}</LiveContext.Provider>;
}

export function Home({ residentId, residentName }: { residentId: string; residentName: string }) {
  const live = useLive();
  useEffect(() => {
    void live?.ready.then(() => live.watch(residentId));
  }, [live, residentId]);

  // Her layout owns her look (client#30): set on mount, gone with her.
  useResidentTheme(residentId);
  // The bell is on every page, and it lists the house queue's items that
  // wait on him: his house's notices keep it current wherever he is (the
  // witness, 2026-11-28: a finished item stayed "ready for review").
  useMyHouseLive();
  const notifications = useNotificationsAsk();
  const bell = useQuery({
    queryKey: residentKey(residentId, 'bell'),
    queryFn: () => api.needsYou(residentId),
  });
  // What waits on the operator (apsu#31), counted in for a super admin.
  const operatorItems = useOperatorQueue();

  return (
    <Shell
      residentId={residentId}
      residentName={residentName}
      // A backlog step or a house check-in's miss rings once in the house (brain#161, sunna/checkins#22): counted on the bell it
      // rings on. A task's post is a notice, never counted (brain#174).
      waiting={(bell.data ?? []).filter((e) => e.kind !== 'notifications' && e.about.rings !== false && e.counted !== false).length + (notifications.ask ? 1 : 0) + operatorItems.length}
      failing={(bell.data ?? []).some(isFailure)}
      onReconnect={() => void live?.reconnect()}
      renderTab={(tab, path) =>
        tab === 'chat' ? (
          <ChatTab residentId={residentId} residentName={residentName} path={path} />
        ) : tab === 'records' ? (
          <RecordsTab residentId={residentId} path={path} />
        ) : tab === 'soul' ? (
          <SoulTab path={path} />
        ) : (
          <TimeTab path={path} />
        )
      }
    />
  );
}
