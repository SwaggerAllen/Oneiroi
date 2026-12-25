---
paths:
  - lib/oneiroi/kumbukumbu/conversation.ex
  - lib/oneiroi/kumbukumbu/conversation/commands.ex
  - lib/oneiroi/kumbukumbu/conversation/router.ex
  - lib/oneiroi/kumbukumbu/conversation/snapshot.ex
  - lib/oneiroi/kumbukumbu/conversation/limit_matcher.ex
scope: The conversation stream: its aggregate, commands, router, snapshot and the limit rule its capture applies.
---

# kumbukumbu/conversation

One stream per session, the aggregate deciding on its commands, and its snapshot. Its code is the aggregate, its commands, router and snapshot codec, and the limit matcher, as the file map lists.

## #1 Owns

The conversation aggregate and its state, the commands its siblings dispatch through its facade, its snapshot (kumbukumbu#172), and the coder's limit read from a runtime's report (kumbukumbu#171).

## Depends on

What its code calls, as its nested boundary declares it.

Boundary deps, as `lib/oneiroi/kumbukumbu/conversation.ex` declares them: kumbukumbu/error, kumbukumbu/events, kumbukumbu/sessions.
