import type { ComponentType, ReactNode } from 'react';
import { afterEach, vi } from 'vitest';
import { useDrafts } from './next/state/drafts';

// Every screen moves by navigating (client#30), so a screen rendered on
// its own in a test needs a router, as it has in the app and in a story.
// Testing Library's `render` is given one here, for every test: a router
// over the window's hash (`Routed`), outside any wrapper the test passes,
// so a test sets where it starts with `window.history.replaceState` and
// reads where it went off `window.location.hash`. Under a router already
// (a story's frame), it adds nothing.
vi.mock('@testing-library/react', async (importOriginal) => {
  const rtl = await importOriginal<typeof import('@testing-library/react')>();
  const { Routed } = await import('./next/state/Routed');
  const render = ((ui: Parameters<typeof rtl.render>[0], options?: Parameters<typeof rtl.render>[1]) => {
    const Given = options?.wrapper as ComponentType<{ children: ReactNode }> | undefined;
    const wrapper = ({ children }: { children: ReactNode }) => <Routed>{Given ? <Given>{children}</Given> : children}</Routed>;
    return rtl.render(ui, { ...options, wrapper });
  }) as typeof rtl.render;
  return { ...rtl, render };
});

// Drafts outlive a screen on purpose (client#31); a test starts with none.
afterEach(() => {
  useDrafts.setState({ drafts: {} });
  try {
    sessionStorage.clear();
  } catch {
    // no storage here
  }
});
