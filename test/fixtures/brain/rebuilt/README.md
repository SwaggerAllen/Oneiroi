# Rebuilt native definitions for 223.4, 2026-12-18

Rebuilt, never captured. At 22:20, 22:22 and 22:26 UTC the latest first-parent
main commit was 3fee66eed40fdb637b555f9425f54b92a373d203 and staging was
18ed418a850c5e556b0ec3b72b4fdde2238d71b9. Their brain/tools tree, tools.ex
and test/fixtures/brain/tool_definitions.json agree. native.json uses that
fixture's expanded definitions (including descriptions), the native folded
description and schema from Family, and Action's registry checked against
each expanded oneOf after help. These are candidates before resident filters.
Selections defaults expand memory and journal in core, household on household,
rounds, work_run and free_time, folding household on chat and checkin.
Git shows no presentation change in the interval.

For every ref below these fixtures lack the deployment receipt and the
platform records needed to reconstruct the exact offer. TurnSurface keeps
the kind, additions and opening time. The recorded tool_surface injection
keeps the notice as sent. Compare it with a rendering using the settings
history (brain_surface_event) and holds at opening. These candidates alone
cannot establish which families were folded or which model answered. No time precise
enough to select a different revision was supplied for the journal batch.

Scarlett's reports as cited in the proposal §3, session
scarlett:transcript/qygGfpCa51XcjHQ3nO-nhg/

* _6sxIU_vWNmIzCbf F3 memory `{"action":"feedback"}` refused, followed by
  4PNtm2UYA4uaEfLy. F2 cannot be recovered, because no captured raw reply
  call was located. The account there is recollection. Test F2 is synthetic.
* 4PNtm2UYA4uaEfLy, uwDLmLbr3CzSW2yt and eGfyMMcqZgu-7n-q collectively
  cite F1 household `{"action":"read"}` twice around 22:22, shelf successes,
  and F4 at 22:26 `{"action":"read","path":"threads/2026-12-18-tool-families-work"}`
  succeeding. The report does not assign each read to an individual ref.

scarlett:transcript/uWtHRsFtrT0G0BhSGckFpg/JNth4VcR6PezVZi5 F5 journal
`{"action":"add"}` seven times in one batch, seven refusals, followed by
6-HiohyFzfVExjnx with successful feedback.

**Fourth check NOT satisfied.** Production requests are inaccessible.
F3 and F5 have later assistant rounds at different turn refs. Whether either
request contained the refusal and which loop paths ran remain unknown.
Replays test current behaviour only. Compare future wakes separately.

The compatibility baseline is the later build parent
d115d8cdc93bd88ff9011bda5bc09ecd128050ac. Its only changed expanded family
since the rebuild is preserved in ../staging_bookmark.json. ../discovery.json
records the pre-change answers with the test's empty resident and this
directory as source root. Only the lookup labels of the old shelf, own threads
and books rows change to list. These are test answers, never transcript evidence.
