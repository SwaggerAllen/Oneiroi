import { useState } from 'react';
import { ToggleButton, ToggleButtonGroup } from 'react-aria-components';
import { citationHref } from '../shell/paths';
import { useServerName } from '../shell/serverName';
import { useSubject } from '../state/resident';
import { useNav } from '../state/nav';
import { chatPath, chatView, type ChatView } from '../state/sections';
import { Mail } from '../inbox/Mail';
import { Chat } from './Chat';
import * as css from './chatTab.css';
import { citationString, documentPath, type Citation } from './cite';
import { screenOf } from './citeKinds';
import { Peek } from './Peek';
import { Sessions } from './Sessions';
import { SuccessionBanner } from '../succession/Touches';

/**
 * The Chat tab (ui-structures.md D): Conversation | Sessions | Mail, and
 * the peek. The view is the address's (client#31): the conversation at
 * the tab's root, `sessions`, `mail`; each a navigation, so Back returns
 * from it and the tab tapped again opens the conversation.
 */
export function ChatTab({ residentId, residentName, path }: { residentId: string; residentName: string; path: string }) {
  const view = chatView(path);
  const [peek, setPeek] = useState<Citation | null>(null);
  const { go, open } = useNav();
  const subject = useSubject();
  const server = useServerName();
  const setView = (v: ChatView) => go({ tab: 'chat', path: chatPath(v) });
  // `turn/<session>/<turn>` (from search): the conversation, at that turn.
  const [, session, turn] = path.startsWith('turn/') ? path.split('/') : [];
  const jump = session && turn ? { session, turn } : null;

  const openFully = (c: Citation) => {
    setPeek(null);
    if (documentPath(c)) {
      const href = citationHref(screenOf(subject), { doc: citationString(c) }, server);
      if (href) open(href.slice(1));
    } else {
      go({ tab: 'records', path: `cite/${c.kind}/${c.ref}` });
    }
  };

  return (
    <div className={css.tab}>
      <ToggleButtonGroup
        aria-label="Chat view"
        selectionMode="single"
        disallowEmptySelection
        selectedKeys={[view]}
        onSelectionChange={(keys) => setView([...keys][0] as ChatView)}
        className={css.switcher}
      >
        <ToggleButton id="conversation" className={css.option}>
          Conversation
        </ToggleButton>
        <ToggleButton id="sessions" className={css.option}>
          Sessions
        </ToggleButton>
        <ToggleButton id="mail" className={css.option}>
          Mail
        </ToggleButton>
      </ToggleButtonGroup>
      {/* While a succession is underway: back to it (screen:next-succession). */}
      <SuccessionBanner />
      <div className={css.body}>
        {/* Both stay mounted: the conversation keeps its place and its draft. */}
        <div className={css.pane} hidden={view !== 'conversation'}>
          <Chat residentId={residentId} residentName={residentName} onCite={setPeek} jump={jump} />
        </div>
        <div className={css.pane} hidden={view !== 'sessions'}>
          <Sessions residentId={residentId} onConversation={() => setView('conversation')} />
        </div>
        <div className={css.pane} hidden={view !== 'mail'}>
          {view === 'mail' && <Mail onCite={setPeek} />}
        </div>
        <Peek residentId={residentId} citation={peek} onClose={() => setPeek(null)} onOpenFully={openFully} onCite={setPeek} />
      </div>
    </div>
  );
}
