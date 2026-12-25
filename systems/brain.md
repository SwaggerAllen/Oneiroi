---
paths:
  - lib/oneiroi/brain.ex
  - lib/oneiroi/brain/legacy_workers.ex
  - test/oneiroi/brain/legacy_workers_test.exs
  - lib/oneiroi_web/routes/brain.ex
legacy: 228
---

# brain

The resident's canonical agent loop (spec §5). Named for its function
until the author names it, as the client is (`design/names.md`):
spec §6 does not list it among the systems, and spec §8 ships it as the
`brain` adapter, the core's own.

It is how a resident thinks and acts on the platform: every turn of hers, whoever or whatever opens it, is assembled, run and captured here, and every tool she holds is offered and run here, whichever system keeps what the tool reaches. Its parts are the subsystems below; this file keeps only the rules that bind all of them, and its file map only the boundary module, the old worker names kept for one release, and the route mount. The boundary module is the system's facade: it gathers what every subsystem declares (settings, errors, processes, queues, topics, tool families) through the system's registries (apsu#93) and calls each subsystem only through that subsystem's own facade.
## Subsystems

<!-- oneiroi:subsystems -->
- **bookmarks**: Her memory tools: bookmarks, revisions, positions, seeds, habits, nouns, traversal, the door, feedback, citations, conversations read back and the night passes' notes. (`systems/brain/bookmarks.md`)
- **creation**: The model calls of making a resident and her files: drafting with the witness, the creation flow's drafts and reads, and its trial suggestions. (`systems/brain/creation.md`)
- **error**: The brain's error component: the one module every subsystem's errors are built with, each subsystem declaring its own kinds. (`systems/brain/error.md`)
- **library**: Her tools for the library, her documents, books, letters, the household's shelf and threads, the reacts, and the platform's source. (`systems/brain/library.md`)
- **live**: What a running turn says while it runs: the session's live status and broadcasts, and the progress note every subsystem writes to. (`systems/brain/live.md`)
- **needs_you**: What waits on a member: the witness's needs-you list and its sources, the bell, its pushes, and what waits on her. (`systems/brain/needs_you.md`)
- **plugins**: The memory slots a turn's context is assembled from: each plugin and its section, the contract's and the recall's sections, and their consent. (`systems/brain/plugins.md`)
- **queue**: The house queue from her side: the queue tools, the merge watch and merge pass, the pull-requests port, and delegated sessions. (`systems/brain/queue.md`)
- **runner**: Her turns on a runner: the runtime setting, the runner's role and routes, the board and its leases, slots, and runs. (`systems/brain/runner.md`)
- **succession**: Her succession tools, a succession's wake and trial, and the house's tools in a succession's workspace. (`systems/brain/succession.md`)
- **toolkit**: The kit every tool family is written with: arguments and their checks, the shared phrasing, the answer and its delivery, paging and cuts, the tool spec, the read contract's reach, and the citable table. (`systems/brain/toolkit.md`)
- **tools**: The tool set as one machine: each tool's spec and family, the one execution path, the structural check, paging and cuts, counting and the surface. (`systems/brain/tools.md`)
- **turn**: A turn from its opening to its capture: the session, the assembly, the tool loop, its endings and notices, wakes, trials, the oracle and the preview. (`systems/brain/turn.md`)
<!-- /oneiroi:subsystems -->

## #1 Owns

The brain owns what its subsystems own, each in its own file's Owns, and nothing beyond them.

## #2 Standing decisions

- **#6 The socket's principal is a token, never the cookie.** A socket session would want a CSRF token this app does not keep (its CSRF defence is the Origin check, `systems/gaia.md` #5); the client mints a five-minute socket token, a script uses its API token, and checking the whole origin against the accepted set is the socket's equivalent of the Origin check. The socket checks the whole origin, scheme, host and port, against the endpoint's accepted origins; an upgrade with no Origin is a script's, admitted on its token.
- **#92 The brain names domains and reaches across them on purpose.** (kumbukumbu#72.) `domain_tag` (a write) names the domain a turn is in, this one by default, whose life the witness's, hers or the conversation's counterpart, or none for the common room; it is the conversation's domain from then on. A turn's context carries a domain section while the conversation is in one, naming the domain and whose life it is a part of, silent in the common room, so she never answers inside a line she cannot see. `transcript_search` and `bookmark_list` can reach across domains, her deliberate cross; `transcript_read` reads any conversation of hers, never scoped. The composer's domain rides the submitted message and is named when its turn starts, never when it is queued, so a message waiting behind a running turn cannot move that turn's domain; a batch takes its newest message's.

## #8 Initial vs target

Initial (P1, slices 2 to 4): #1, over the main session, with the memory
and soul tools, the identity files, the index, the behaviours and
compaction in the context, and drafting. Target: free-time sessions on
their own budget line, sessions opened by wake, the rest of the MCP tool
table by role, the pinned chat model (spec §5).

## #9 Depends on

The union of its subsystems' Depends on, which the audit holds to `lib/oneiroi/brain.ex`'s `use Boundary`; of the systems it reaches, the schedule reaches back only through its wake port (sunna#12), judgement only through its trial port (eunomia#10, eunomia#16), and the audits, the library and truss never reach back.
