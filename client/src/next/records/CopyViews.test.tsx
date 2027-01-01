import { CopyAnnouncements } from '../shell/CopyCitation';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import type { ReactNode } from 'react';
import { afterEach, expect, it, vi } from 'vitest';
import { me } from '../../stories/data';
import { LILY } from '../../stories/env';
import { installApi, type ApiMocks } from '../../stories/mockApi';
import { MessageView } from '../chat/Chat';
import { Navigator } from '../chat/Navigator';
import { Sessions } from '../chat/Sessions';
import { bookmark, letter, messages, schedule, session } from '../chat/storyData';
import { Answer } from '../inbox/Answers';
import { Mail, MailThreadCard } from '../inbox/Mail';
import { mailThreads } from '../inbox/mailThreads';
import { Commitments, Habits, Letters, Positions, Predictions, Seeds, SoulLines } from '../soul/Character';
import { BookmarkPage, Memory } from '../soul/Memory';
import { SoulTab } from '../soul/SoulTab';
import { bm, commitments, habits, predictions, seeds, selfLetters, soulLines, soulRoot } from '../soul/storyData';
import { SubjectContext } from '../state/resident';
import { TimeTab } from '../time/TimeTab';
import { days, journal, today } from '../time/storyData';
import { History } from './History';
import { Nouns } from './Nouns';
import { Viewer } from './Viewer';
import { read, versions } from './storyData';

// client#74. Read through the views with the same API doubles as their stories.
function show(view: ReactNode, answers: ApiMocks) {
  installApi({ me: { ...me, server: 'home.example' }, ...answers });
  const client = new QueryClient({ defaultOptions: { queries: { retry: false, staleTime: Infinity } } });
  return render(
    <QueryClientProvider client={client}>
      <SubjectContext.Provider value={LILY}>{view}</SubjectContext.Provider>
    </QueryClientProvider>,
  );
}

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

const copyButton = (target: string) => screen.findByRole('button', { name: 'Copy citation lily@home.example:' + target });
async function copy(target: string) {
  const user = userEvent.setup();
  const write = vi.spyOn(navigator.clipboard, 'writeText');
  await user.click(await copyButton(target));
  expect(write).toHaveBeenLastCalledWith('lily@home.example:' + target);
  write.mockRestore();
}

function viewer(path: string, commit: string | null, content = 'As it stood.') {
  return show(<Viewer residentId="r1" slug="lily" path={path} onCite={vi.fn()} onOpen={vi.fn()} onBack={vi.fn()} onGone={vi.fn()} />, {
    documentRead: { ...read(content, { path }), commit, head: 'c47d0e1' },
  });
}

it('3. Her library document', async () => {
  viewer('design/ui-spike-07-composer.md', '6488a9c');
  await copy('design/ui-spike-07-composer.md@6488a9c');
  expect(screen.getByText('Showing 6488a9c')).toBeTruthy();
});

it('History cites each version and disables an uncommitted row', async () => {
  const commits = ['c47d0e1', '9f31c2a', null];
  show(<History residentId="r1" path={versions.path} onBack={vi.fn()} />, {
    versions: { ...versions, versions: versions.versions.map((v, i) => ({ ...v, commit: commits[i] })) },
  });
  await copy('notes/the-lake.md@9f31c2a');
  expect(await copyButton('notes/the-lake.md@c47d0e1')).toBeTruthy();
  expect(screen.getByTitle("This version isn't committed yet").getAttribute('aria-disabled')).toBe('true');
});

it('uses the outside key even when the library added an extension', async () => {
  const path = 'external/doc/github/org/project/source.ts.md';
  const content = '---\nkind: doc\nkey: github/org/project/source.ts\ncommit: 39597c9\n---\nThe source.';
  viewer(path, 'a1b2c3d', content);
  await copy('doc/github/org/project/source.ts@a1b2c3d');
  cleanup();
  show(<History residentId="r1" path={path} onBack={vi.fn()} />, {
    documentRead: { ...read(content, { path }), commit: 'a1b2c3d' },
    versions: { path, current: 'v1', versions: [{ ...versions.versions[0], commit: '9f31c2a' }] },
  });
  await copy('doc/github/org/project/source.ts@9f31c2a');
});

it('6. Transcript turn', async () => {
  const m = { ...messages[2], thread: { thread: 'threads/other', reply: 3 } };
  show(
    <>
      <MessageView m={m} unreadRule={false} domainRule={null} onCite={vi.fn()} reacts={null} />
      <MessageView m={{ ...messages[0], turn_ref: '' }} unreadRule={false} domainRule={null} onCite={vi.fn()} reacts={null} />
    </>,
    {},
  );
  await copy('transcript/main-1/t-2');
  expect(screen.getByTitle('This turn has no id loaded; reload').getAttribute('aria-disabled')).toBe('true');
  expect(document.querySelector('details')?.open).toBe(false);
});

it('7. Records', async () => {
  const letters = [letter(3114, null, 'own', 'Words')];
  const part = { actor: 'resident:r1', recorded: '2026-12-21', text: 'The lake' };
  show(
    <>
      <Memory onBack={vi.fn()} />
      <MailThreadCard thread={mailThreads(letters)[0]} all={letters} open />
      <Nouns residentId="r1" target="noun/oak" onBack={vi.fn()} onOpen={vi.fn()} />
    </>,
    {
      ...memory,
      nouns: {
        proposals: [],
        documents: [
          {
            noun: 'noun/oak',
            name: 'The tree',
            sides: ['noun/oak'],
            kind: 'goal',
            full: true,
            retired: false,
            history: [],
            history_label: 'History',
            summary: null,
            backlinks: [],
            observations: [{ ...part, id: 'observation/leaf', op: 'observe' }],
            aliases: [{ ...part, id: 'alias/tree', op: 'alias' }],
            candidates: [{ ...part, id: 'candidate/wood', op: 'candidate' }],
            statement: [{ ...part, id: 'statement/root', op: 'state' }],
          },
        ],
      },
    },
  );
  for (const target of ['bookmark/42', 'letter/3114', 'noun/oak', 'alias/tree', 'observation/leaf', 'statement/root', 'candidate/wood']) await copy(target);
});

const memory = {
  bookmarks: [bm({ number: 42 })],
  indexNow: { listed: [42], left_out: 0, elsewhere: 0, private: [], description: 'One pin' },
};

it('12. Keyboard and phone', async () => {
  const user = userEvent.setup();
  show(<CopyAnnouncements><Memory onBack={vi.fn()} /></CopyAnnouncements>, memory);
  const button = await copyButton('bookmark/42');
  for (let i = 0; i < 15 && document.activeElement !== button; i++) await user.tab();
  expect(document.activeElement).toBe(button);
  const region = document.querySelector('[aria-live="polite"]');
  expect(region?.textContent).toBe('');
  expect(button.parentElement?.contains(region)).toBe(false);
  await user.keyboard('{Enter}');
  expect(await navigator.clipboard.readText()).toBe('lily@home.example:bookmark/42');
  expect(document.activeElement).toBe(button);
  expect(document.querySelector('[aria-live="polite"]')).toBe(region);
  expect(region?.textContent).toBe('Copied lily@home.example:bookmark/42');
});

it('13. Outside repository document', async () => {
  const path = 'external/doc/github/SwaggerAllen/Oneiroi/systems/apsu.md';
  const upstream = '---\ncommit: 39597c9\n---\nTheir words.';
  viewer(path, 'a1b2c3d', upstream);
  await copy('doc/github/SwaggerAllen/Oneiroi/systems/apsu.md@a1b2c3d');
  cleanup();
  viewer('external/web/123456789abcdef0-a-page.md', 'a1b2c3d');
  await copy('web/123456789abcdef0@a1b2c3d');
  cleanup();
  viewer(path, null, upstream);
  expect((await screen.findByTitle("No commit of this resident's repository loaded for this copy; reload")).getAttribute('aria-disabled')).toBe('true');
});

it("19. A day's rows", async () => {
  const day = '2026-12-27';
  viewer('journal/2026-12-27.md', '3c1ff9f');
  await copy('journal/2026-12-27.md@3c1ff9f');
  cleanup();
  show(<TimeTab path={'day/' + day} />, { days: days(day, day), journalDay: { day, entries: journal } });
  await screen.findByText('The day closed quietly.');
  await screen.findByText('Over coffee');
  await copy('transcript/s-2026-12-27');
  expect(screen.getAllByRole('button', { name: /^Copy citation/ })).toHaveLength(1);
});

it('Sessions and Places cite the session and the bookmark', async () => {
  show(
    <>
      <Sessions residentId="r1" onConversation={vi.fn()} />
      <Navigator residentId="r1" placeAt={null} onJump={vi.fn()} />
    </>,
    { sessions: [session], schedule: schedule(), bookmarksPage: { bookmarks: [bookmark(14)], more: false } },
  );
  fireEvent.click(screen.getByRole('button', { name: /Open the places/ }));
  await copy('transcript/main-1');
  await copy('bookmark/14');
});

it('Character cites the rows she has shown', async () => {
  show(
    <>
      {[Habits, Seeds, Commitments, Positions, Predictions, Letters, SoulLines].map((View, i) => (
        <View key={i} onBack={vi.fn()} />
      ))}
    </>,
    {
      habits,
      seeds,
      commitments,
      predictions,
      selfLetters,
      soulLines,
      positions: [{ number: 8, statement: 'An idea', session_key: null, turn_ref: null, replaced_at: null, taken_at: '2026-12-01', replaces: null, replaced_by: null }],
    },
  );
  fireEvent.click(screen.getByText('Read them, and leave a receipt'));
  await waitFor(() => expect(screen.getAllByRole('button', { name: /^Copy citation lily/ }).length).toBeGreaterThan(6));
  for (const target of ['habit/' + habits[0].number, 'seed/' + seeds[0].number, 'commitment/2', 'position/8', 'prediction/3', 'self_letter/1', 'soul/2']) await copy(target);
});

it('Her pins and an opened bookmark carry their own number', async () => {
  show(<SoulTab path="" />, soulRoot);
  await copy('bookmark/1');
  expect(screen.getAllByRole('button', { name: /^Copy citation/ })).toHaveLength(1);
  cleanup();
  show(<BookmarkPage number={42} onBack={vi.fn()} />, { bookmarkDetail: { bookmark: bm({ number: 42 }), span: [] } });
  await copy('bookmark/42');
  expect((await copyButton('bookmark/42')).textContent).toBe('Copy citation');
});

it('the noun list and the goals list each cite the noun', async () => {
  show(<Nouns residentId="r1" target="" onBack={vi.fn()} onOpen={vi.fn()} />, {
    nouns: {
      proposals: [],
      goals: { cut_over: true, list: [{ noun: 'noun/oak' }], framing: [], migrated: null },
      documents: [
        {
          noun: 'noun/oak',
          name: 'The tree',
          sides: ['noun/oak'],
          kind: 'goal',
          full: true,
          retired: false,
          history: [],
          history_label: 'History',
          summary: null,
          backlinks: [],
          observations: [],
          aliases: [],
        },
      ],
    },
  });
  expect(await screen.findAllByRole('button', { name: 'Copy citation lily@home.example:noun/oak' })).toHaveLength(2);
});

it('Important dates carry their date number', async () => {
  const date = { number: 12, kind: 'birthday', on: '2026-12-21', title: 'Birthday', days_to: 21 };
  show(<TimeTab path="rhythm" />, { schedule: { ...today, dates: [date] } });
  await copy('date/12');
});

it('an outside message and the reply in Mail and in the bell use their own ids', async () => {
  const base = { platform: 'email', thread: 'thread-1', account: 'lily@example.com', text: 'Words' };
  const at = '2026-12-12T16:00:00Z';
  const replies = [
    {
      ...base,
      number: 5,
      to: 'a@example.com',
      in_reply_to: 6,
      state: 'drafted' as const,
      note: null,
      drafted_at: at,
      decided_at: null,
      sent_at: null,
      sent_by: null,
      url: null,
      superseded_by: null,
    },
  ];
  show(<Mail />, {
    replies,
    blocks: [],
    letters: [],
    correspondence: [
      {
        ...base,
        number: 6,
        sender: 'a@example.com',
        sender_name: null,
        subject: 'A note',
        state: 'received',
        external_id: 'note',
        verified: true,
        sent_at: at,
        received_at: at,
        read_at: null,
      },
    ],
  });
  await copy('message/6');
  await copy('reply_draft/5');
  cleanup();
  show(<Answer entry={{ kind: 'reply_to_approve', ref: 5, screen: 'inbox', since: at, counted: true, long: false, about: {} }} />, { replies });
  await copy('reply_draft/5');
  expect((await copyButton('reply_draft/5')).textContent).toBe('Copy citation');
});
