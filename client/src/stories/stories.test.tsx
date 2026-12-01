import { composeStories, setProjectAnnotations } from '@storybook/react-vite';
import { act, cleanup, render } from '@testing-library/react';
import type { ComponentType } from 'react';
import { afterEach, describe, expect, it } from 'vitest';
import preview from '../../.storybook/preview';

// Every story renders (conventions §9: stories are the client's render
// tests): each one mounts under the same frame Storybook gives it, with
// its mocks, and must not throw. A story that needs a call it did not
// mock shows loading rather than failing here; that is a review matter.
setProjectAnnotations(preview);

// jsdom has neither matchMedia (useWide) nor Element.animate (the tab
// dissolve); a browser always has both.
window.matchMedia ??= (query: string) =>
  ({ matches: false, media: query, onchange: null, addEventListener: () => undefined, removeEventListener: () => undefined, addListener: () => undefined, removeListener: () => undefined, dispatchEvent: () => false }) as MediaQueryList;
Element.prototype.animate ??= () => ({ finished: Promise.resolve(), cancel: () => undefined, onfinish: null }) as unknown as Animation;

type StoryModule = Parameters<typeof composeStories>[0];
const modules = import.meta.glob<StoryModule>('../**/*.stories.tsx', { eager: true });

afterEach(cleanup);

for (const [path, module] of Object.entries(modules)) {
  describe(path.replace('../', ''), () => {
    for (const [name, story] of Object.entries(composeStories(module))) {
      const Story = story as ComponentType;
      it(name, async () => {
        const { container } = render(<Story />);
        await act(async () => {
          await new Promise((r) => setTimeout(r, 0));
        });
        expect(container).toBeTruthy();
      });
    }
  });
}
