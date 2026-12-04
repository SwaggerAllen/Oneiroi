import { createContext, useContext, useState, type ReactNode } from 'react';
import { createHashRouter, RouterProvider, useInRouterContext } from 'react-router';
import { useTrackLocation } from './nav';

// A router for a screen rendered alone (a story, a test): one catch-all
// route over the window's hash, so a screen's navigations change the
// address exactly as they do in the app (client#30), and a test reads
// them off `window.location.hash`. Under the app's own router it adds
// nothing.

const Slot = createContext<ReactNode>(null);

function Here() {
  useTrackLocation();
  return <>{useContext(Slot)}</>;
}

function OwnRouter({ children }: { children: ReactNode }) {
  const [router] = useState(() => createHashRouter([{ path: '*', element: <Here /> }]));
  return (
    <Slot.Provider value={children}>
      <RouterProvider router={router} />
    </Slot.Provider>
  );
}

export function Routed({ children }: { children: ReactNode }) {
  return useInRouterContext() ? <>{children}</> : <OwnRouter>{children}</OwnRouter>;
}
