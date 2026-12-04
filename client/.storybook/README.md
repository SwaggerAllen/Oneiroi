# Stories

One story file per page and shared component, beside it (`Foo.stories.tsx`),
titled by area (`Chat/Navigator`, `Records/Tree`, `Settings/Backups` …) so
the sidebar groups them. One story per state: typical, empty, loading,
error, and the edges worth seeing (long text, a narrow phone).

## No network

Every story renders inside `withEnv` (`src/stories/frame.tsx`, typed by
`env()` in `src/stories/env.ts`), applied in
`preview.tsx`. It is driven by `parameters.env`:

```ts
parameters: {
  env: {
    api: { files: [{ name: 'SOUL.md', content: '…' }], needsYou: PENDING, theme: fail(500) },
    shell: { connection: 'offline' },   // useShell state over its first state
    subject: HOUSE,              // default LILY (r1)
    width: 'narrow',             // phone 390 (default) | narrow 320 | wide 1180 | full
    hash: '#/r/lily/records/doc/notes/the-lake.md',   // where the story starts (client#30)
    stacks: { '/r/lily|records': ['', 'doc/notes/the-lake.md'] },   // tabs' stacks remembered before it
  },
}
```

The frame puts a router over the window's hash under every story
(`Routed`, client#30): where the story is, the tab open, the page and
its path are the address (`hash`), never the store.

`api` (`src/stories/mockApi.ts`) swaps **every** method on the client's
`api` object before the story renders: a named method answers with its
value (or a function of its arguments), `PENDING` never settles, and
`fail(status, meaning)` rejects with a `RequestFailed`, as the server
would. A method the story does not name never settles, so a forgotten read
shows as loading rather than reaching out. `window.fetch` itself refuses
in Storybook, as a backstop.

Each story gets its own query cache (retries off) and the store reset, so
nothing leaks between stories. Mock data lives in `src/stories/data.ts`
and the areas' own fixtures (`src/next/succession/fixtures.ts`).

The `wide` width widens the frame only; layouts that switch on the
900px media query need the viewport itself widened in the toolbar.
