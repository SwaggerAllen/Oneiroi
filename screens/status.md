---
paths: []
---

# status

Status (spec §10). Partly built: the operator's Status page shows the subject resident's
heartbeats and restarts (screen:next-operator); the page for
self-hosters (spec F51) is not built. This doc is what the first UI pass
left for it; it has no file map of its own. The state list lives in the stories alone once they exist
(DESIGN §4); nothing here names a state.

## #1 Shows

Deploy, services, timers, pins, the last backup commit and whether its root matched; the same page for self-hosters.

## #2 Does

Read only.

## #3 Rules from the design system

Approve-and-wake exists only where a wake makes sense; every other
approval is reject or approve. A destructive action confirms once in
place by the button changing to its consequence, never in a modal. A
number the spec calls a bound says so beside it. Nothing says "AI", "the
model", "generate", "regenerate" or "error" as a heading, and "AI
refused" is never a feedback option. The client says Lily, you, your
agreement with Lily, who looks after Lily; the schema's words appear
only in settings and contract copy or not at all.
