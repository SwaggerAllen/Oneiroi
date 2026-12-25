---
paths:
  - lib/oneiroi/seshat/words.ex
  - lib/oneiroi/seshat/words/**
  - test/oneiroi/seshat/words_test.exs
scope: The house files' words as pure functions: front matter read and written, its values, the checks on a title and a text, a house repository's paths, and a loaded thread's kind, posters and text.
---

# seshat/words

The house files' words, as every part that reads or writes a house's or a succession workspace's files takes them: a file's front matter parsed and rendered, the values it holds (one line, an instant, a positive number, a short commit), the checks on a title and a text, the paths of a house's repository (a thread's, a reply's, a household document's, a slug), and what a thread already loaded says (its kind and task, its posters, its last reply, the document a post is on, the whole thread or its newest replies as text). Its code is `lib/oneiroi/seshat/words.ex` and `lib/oneiroi/seshat/words/`. Every function is pure, so its facade's exports carry no span; loading a file or a thread, and every write, stay seshat/workspace's.

## #1 Owns

The front matter's format and the shape of a house repository's paths, as pure functions. No rows, no events, no settings and no processes.

## Decisions

None of its own yet.

## Depends on

Boundary deps, as `lib/oneiroi/seshat/words.ex` declares them: seshat, seshat/kinds.

A nested boundary inside `lib/oneiroi/seshat.ex`'s (plan 3.7); `seshat` is that parent, for what every subsystem shares and no one owns: the events, the commands and the store's schemas. Each `seshat/<name>` named here is called through its facade. A leaf: seshat/kinds is read for a household document's path, and no subsystem it calls calls it back.
