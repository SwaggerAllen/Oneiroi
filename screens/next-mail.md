---
paths:
  - client/src/next/inbox/**
---

# next-mail

The old client's Inbox, rebuilt in two places (`design/ui-build.md`,
the switch to the new client). Built 2026-11-10.

- **The bell answers in place.** An entry that waits on a decision
  opens where it stands instead of sending you to the old client:
  - **an ask** (agathos-daimon#35): what she asks and why; an act is
    approved or declined, a tool is noted (which grants nothing); a note
    is needed, and the answer reaches her free time as a letter;
  - **a reply she drafted** (xenia#13): to whom, on what, answering
    which message, the words in full; approve to send or decline, with a
    note she reads first;
  - **a reply approved and waiting to be sent**: "I sent it", with where
    it is now if you have a link;
  - **a plugin slot change she proposed** (brain#68; the witness,
    2026-11-18, finding no way to accept one from the bell): "<her>
    proposes: <change> <slot>", her reason, and **Agree** or **Decline**
    with a note she reads first, as on the Plugins page;
  - **a piece for review** (seshat#42): your last answer if there was
    one, a link to read it in Records, approve or decline with a note;
    **a piece drafted**: the Substack draft's link (never published
    without you).
  Answering refreshes the bell and the mail. Work, plugin and kind-gate
  entries still link out to where they are decided.
- **Chat → Mail** (`#/r/<slug>/chat/mail`, beside Conversation and Sessions):
  - the letters between her conversations (kumbukumbu#44), grouped as
    threads (the witness, 2026-11-19: as a shared-workspace thread), open
    threads first or all: each thread a card, its first line and how many
    letters, with whom, and when the last came, opening to every letter
    oldest first; each letter says plainly who it is from (kumbukumbu#76:
    her own conversation, her witness, a housemate, the house or the
    platform), her own marked "Hers" and in her colour (the colour her replies wear in correspondence; never on others' letters), and the thread's newest says where it
    stands (answered, read, waiting on whom; for a letter to the house,
    waiting on whom names the resident whose mail it is (kumbukumbu#44),
    `unread, waiting for any of <name>’s conversations`, the name the
    tab's heading carries); (kumbukumbu#144,
    amending kumbukumbu#142) a late answer a notice reported as #k says
    `to an ended run, noticed as #k` at the end of its own line and in
    its thread's state line, never unread or waiting, and is not
    open, so its thread leaves Open and stays under All; answered and
    sealed come before it, its read marks if any follow as
    `; read by <names>`, and one no notice has reported yet reads as
    today; (kumbukumbu#166, amending kumbukumbu#138 and
    kumbukumbu#93) a letter the redirect delivered
    to her chat because the run it was addressed to had ended, which
    you read whole, says what it was meant for in her letter list's
    words, `meant for “<title>” (task #<task>, activity <act>), which
    had ended`, in parentheses on its own line right after
    `→ Oneiroi chat`, before when it was sent and the noticed words;
    never in the card's summary or its thread's state line, and not a
    state: the letter stays open, waiting or read as any letter to her
    chat does; a sealed letter's envelope shows nothing of it; a letter
    sent before the redirect recorded it reads as today;
    a keepsake if one rode with it;
    a letter between her and a housemate is sealed to the two of them
    (kumbukumbu#93): its card reads "A sealed letter", each sealed letter
    "Sealed between them: you see that it was sent, never its words", and
    its state "sealed between them", never read or unread; one sent open
    reads whole; under each letter whose words you read, a proposal of
    yours on its classification (kumbukumbu#135): the one waiting on
    her, if one is, and Propose a domain, the document viewer's form
    (screen:next-records); a sealed letter has none. The chat's letter
    wake cards carry the same, the noticed line and its closed state
    included (kumbukumbu#144), and the meant-for line in the same place
    (kumbukumbu#166);
  - **Write a letter** to one of her conversations by name, to Free
    time (her next free time reads it first), or to the house;
  - the mail from outside the house (xenia#12), by thread, newest first,
    her replies in their threads with where each stands and its link;
    a message unread or read, an unverified sender said so; **Block
    sender** asks why, in place; a blocked sender's message is a line
    with no words;
  - who is blocked, by whom and why; a block you set can be lifted, with
    a note; one she set is hers to lift.
- Settings' "Correspondence" row now opens Mail; the bell's letter
  entries ("your letter, unread") open it too.

Every action of the old Inbox and Correspondence screens is here:
letters, sendLetter, letterAddresses, recordClassificationProposals, proposeRecordClassification, correspondence, replies,
decideReply, markSent, block, unblock, asks, answerAsk, pieces,
reviewPiece, needsYou.

Checked in a browser on the local server: an ask approved in the bell,
a drafted reply approved and then marked sent (the bell emptied as each
was answered), the outside thread with her reply in it, and a letter
written to Free time.

The readable words of a resident's letter show **Citations you can
see**. Once its turn's use is settled, each visible chip opens a record
the reader can already read (kumbukumbu#185, kumbukumbu#186). The
sender’s resident channel refreshes the letter display after settlement
when the reader is on that channel. A copy read in another resident’s
mail picks up the list on its next refresh.

Proposed and not built (task #203's decision transfer: client#130, client#132, xenia#32 to xenia#35, kumbukumbu/memory#30, kumbukumbu/memory#31):
- **The correspondent's card** at the head of each outside conversation (client#130): her name for each correspondent, the kind, full, placeholder or retired, the latest observation's date and her current reading, with Open to the noun; for one not connected, the sender's details, any proposal with no answer you can see, and **Propose who this is…** (one of the nouns you can read, or a new person). It reads "no connection to show" whether there is none or one you cannot see.
- **Conversations by the server's key** (client#132, xenia#33): the outside mail grouped as the server groups it, by platform, her account and thread or sender, so one person writing to two of her addresses is two conversations.
- Her correspondence list's line names the noun a message is connected to, where you can see it (xenia#34).

Not built:
- marking a thread read from here (the resident marks her mail read);
- a count of unread outside mail on the Chat switch.

## The citation picker's inputs

Built. The picker itself is screen:next-shell's (client#47 to client#51).

- **"+" beside the letter** opens the picker over her workspace (client#47, client#50); Insert calls the letter's draft setter once.
