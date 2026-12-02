---
paths: []
---

# transcripts

Transcripts (spec §10). Built across Chat and the shell, not as a screen of its own: the
Sessions switch in Chat (screen:next-chat) and the transcripts scope of
Search (screen:next-shell), whose file maps hold them. This doc is what
the first UI pass left for it; it has no file map of its own. The state list lives in the stories alone once they exist
(DESIGN §4); nothing here names a state.

## #1 Shows

Sessions by day: the witness's own and the resident's solo sessions, the latter as locked rows only while the contract makes them private; run kinds hidden unless asked; capture failures as rows.

## #2 Does

Search; open a session; retry a failed capture or mark it lost.

## #3 Rules from the design system

Approve-and-wake exists only where a wake makes sense; every other
approval is reject or approve. A destructive action confirms once in
place by the button changing to its consequence, never in a modal. A
number the spec calls a bound says so beside it. Nothing says "AI", "the
model", "generate", "regenerate" or "error" as a heading, and "AI
refused" is never a feedback option. The client says Lily, you, your
agreement with Lily, who looks after Lily; the schema's words appear
only in settings and contract copy or not at all.
