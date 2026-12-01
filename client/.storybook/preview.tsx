import type { Preview } from '@storybook/react-vite';
import '../src/theme.css';
import { withEnv } from '../src/stories/frame';

// Stories never reach a network (README.md here): `api` is mocked per
// story by withEnv, and fetch itself refuses, so a call that slips past
// the mock fails loudly instead of reaching a server.
window.fetch = () => Promise.reject(new Error('Stories have no network: mock the call in parameters.env.api'));

// Both themes are first-class (the design system's README): every story
// renders under each, selected here rather than per story.
const preview: Preview = {
  globalTypes: {
    theme: {
      description: 'Colour theme',
      toolbar: { icon: 'mirror', items: ['light', 'dark'], dynamicTitle: true },
    },
  },
  initialGlobals: { theme: 'light' },
  parameters: { layout: 'fullscreen' },
  decorators: [
    withEnv,
    (Story, context) => {
      document.documentElement.dataset.theme = String(context.globals.theme ?? 'light');
      return <Story />;
    },
  ],
};
export default preview;
