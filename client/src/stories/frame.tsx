import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import type { Decorator } from '@storybook/react-vite';
import { useState } from 'react';
import { SubjectContext } from '../next/state/resident';
import { useNavMemory } from '../next/state/nav';
import { Routed } from '../next/state/Routed';
import { useShell } from '../next/state/store';
import { useSubjectChoice } from '../next/state/subject';
import { Theme } from '../next/theme/Theme';
import { vars } from '../next/theme/contract.css';
import { LILY, WIDTHS, type StoryEnv } from './env';
import { installApi } from './mockApi';

// Every story renders inside this frame (.storybook/README.md): the
// story's api answers installed, a query cache of its own, the store
// back at its first state plus whatever the story sets, a subject, the
// derived theme, a width, and a router over the story's address
// (`env.hash`, client#30), so its navigations move as the app's do.

function Env({ env, children }: { env: StoryEnv; children: React.ReactNode }) {
  // Set once, before the first render, so the first queries see the mocks.
  const [client] = useState(() => {
    installApi(env.api);
    useShell.setState({ ...useShell.getInitialState(), ...env.shell }, true);
    useSubjectChoice.setState(useSubjectChoice.getInitialState(), true);
    useNavMemory.setState({ ...useNavMemory.getInitialState(), ...(env.stacks ? { stacks: env.stacks } : {}) }, true);
    try {
      window.history.replaceState(null, '', env.hash ?? '#');
    } catch {
      // no history (a test)
    }
    return new QueryClient({ defaultOptions: { queries: { retry: false, staleTime: Infinity, refetchOnWindowFocus: false } } });
  });
  const width = WIDTHS[env.width ?? 'phone'];
  return (
    <QueryClientProvider client={client}>
      <SubjectContext.Provider value={env.subject ?? LILY}>
        <Theme>
          <div style={{ width, maxWidth: '100%', minHeight: 200, background: vars.color.ground }}>
            <Routed>{children}</Routed>
          </div>
        </Theme>
      </SubjectContext.Provider>
    </QueryClientProvider>
  );
}

/** The decorator `.storybook/preview.tsx` applies to every story; `parameters.env` drives it. */
export const withEnv: Decorator = (Story, context) => {
  const env = (context.parameters.env ?? {}) as StoryEnv;
  // A new key per story remounts the frame, so mocks and cache never leak between stories.
  return (
    <Env key={context.id} env={env}>
      <Story />
    </Env>
  );
};
