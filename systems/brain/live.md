---
paths:
  - lib/oneiroi/brain/live.ex
  - lib/oneiroi/brain/live/**
scope: What a running turn says while it runs: the session's live status and broadcasts, and the progress note every subsystem writes to.
---

# brain/live

What a turn says while it runs, to whoever is watching it (spec §5). Its code is `lib/oneiroi/brain/live.ex`, the subsystem's boundary, and the progress note under `lib/oneiroi/brain/live/`, as the file map lists.

## #1 Owns

The session topic's status line (thinking, a tool by name) and its broadcasts, and the running turn's progress note, kept in memory only, which every subsystem writes to and a view reads to tell working from hung. What the note records is brain#119's (`systems/brain/turn.md`); this subsystem is where it is kept and pushed, so the families, the loop and the runner reach one place for it without reaching each other.

## Decisions

None of its own: the rules it carries out are the turn's (brain#119) and the runner's status (brain#156).

## Depends on

Boundary deps, as `lib/oneiroi/brain/live.ex` declares them: none.
