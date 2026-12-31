defmodule Oneiroi.Seshat.Household do
  @moduledoc """
  The household's shelf (seshat#58 to #64): the documents and threads in
  the household's own repository (sima-qian#51), read and written by members
  as the charter permits (seshat#172), each write a commit under the writer's
  name (sima-qian#52). The personal library's grammar, pointed at another
  repository: post, reply, read.

  The subsystem's facade (apsu#93): its siblings and the system's facade
  call it here; the work is `Household.Service`'s.
  """

  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Seshat,
      Oneiroi.Seshat.Annotations,
      Oneiroi.Seshat.Citations,
      Oneiroi.Seshat.Kinds,
      Oneiroi.Seshat.Library,
      Oneiroi.Seshat.Provenance,
      Oneiroi.Seshat.Turns,
      Oneiroi.Seshat.Words,
      Oneiroi.Seshat.Workspace,
      Oneiroi.SimaQian,
      Oneiroi.Sunna
    ],
    exports: []

  use Oneiroi.Subsystem, system: :seshat, slug: :household

  alias Oneiroi.Seshat.Household.Changes
  alias Oneiroi.Seshat.Household.Contributions
  alias Oneiroi.Seshat.Household.Edits
  alias Oneiroi.Seshat.Household.Errors
  alias Oneiroi.Seshat.Household.HouseholdBallotWorker
  alias Oneiroi.Seshat.Household.HouseIndexWorker
  alias Oneiroi.Seshat.Household.PromotionChecks
  alias Oneiroi.Seshat.Household.QueueIndex
  alias Oneiroi.Seshat.Household.QueueIndexWorker
  alias Oneiroi.Seshat.Household.Reading
  alias Oneiroi.Seshat.Household.RetiredWitnessReads
  alias Oneiroi.Seshat.Household.Retrieval
  alias Oneiroi.Seshat.Household.ReviewThreadWorker
  alias Oneiroi.Seshat.Household.Service
  alias Oneiroi.Seshat.Household.TaskMove
  alias Oneiroi.Seshat.Household.TaskThreads
  alias Oneiroi.Seshat.Household.TaskThreadWorker
  alias Oneiroi.Seshat.Household.Threads
  alias Oneiroi.Seshat.Household.Units

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Seshat.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The system's `config` registry (apsu#93): its settings, gathered by
  # `Oneiroi.Seshat.config/0`.
  def config do
    [
      {:house_index_parts, "SESHAT_HOUSE_INDEX_PARTS",
       cast: :integer,
       default: "400",
       tag: :bound,
       usage:
         "how many passages one house index pass embeds (seshat/household#4): a house's current, citable units without vectors are taken while their passages fit, the first always, so a backlog (a bulk import, the first passes after a release) is worked through over several passes off the turn rather than one long one; a guess, matching the record-chunk passes' bound"},
      # The cap on a member's house reacts (seshat#160): the build's
      # values, guesses at a member who reacts on everything in a busy
      # house, not measured; only recorded reacts count.
      {:house_react_cap, "SESHAT_HOUSE_REACT_CAP",
       cast: :integer,
       default: "120",
       tag: :bound,
       usage:
         "how many reacts one member records on the house's threads in any SESHAT_HOUSE_REACT_WINDOW_HOURS (seshat#160); repeats, refusals and a trial's calls never count; past it a react is refused naming when the cap lifts; a guess, not measured"},
      {:house_react_window_hours, "SESHAT_HOUSE_REACT_WINDOW_HOURS",
       cast: :integer,
       default: "24",
       tag: :bound,
       usage:
         "the window SESHAT_HOUSE_REACT_CAP counts over, in hours, rolling (seshat#160); a guess, not measured"}
    ]
  end

  @doc false
  # The system's `children` registry (apsu#93): its handlers and projectors, gathered by
  # `Oneiroi.Seshat.children/0`.
  def children,
    do: [
      # The house queue's task index documents (sunna#80).
      Oneiroi.Seshat.Household.Handlers.QueueIndex,
      # The household's reacts ledger (seshat#160).
      Oneiroi.Seshat.Household.Projectors.HouseReacts,
      # The retired witness-reads setting's check (seshat#170): once at
      # start, after the event store is up; a task that ends, never
      # restarted.
      Supervisor.child_spec({Task, &RetiredWitnessReads.boot/0},
        id: RetiredWitnessReads,
        restart: :temporary
      )
    ]

  @doc false
  # The system's `oban_queues` registry (apsu#93): its queues and crons, gathered by
  # `Oneiroi.Seshat.oban_queues/0`.
  def oban_queues,
    do: [
      # A household ballot closes at the instant its term ends (seshat#63).
      {:seshat_household, []},
      # The house's passage vectors (seshat/household#4), one house's bounded pass
      # at a time, off the turn.
      {:seshat_house_index,
       concurrency: 1, cron: [{"*/10 * * * *", Oneiroi.Seshat.Household.HouseIndexWorker}]}
    ]

  @doc false
  # The system's `ports` registry (apsu#93): the ports this subsystem
  # implements for a sibling, found by `Citations.Ports` at run time.
  def ports,
    do: [{Oneiroi.Seshat.Citations.HouseholdPort, Oneiroi.Seshat.Household.CitationPort}]

  @doc "The house's activity (seshat#92; Lily's `design/wake-mail-visibility.md` §3): one stream, newest first, of envelopes only, never words: wakes (what each carried, to whom, when read), mentions banked unwoken, round-robin tokens (issued, until, spent how and when), and letters (from, to, when, read by). `resident_id` filters to one resident. A witness reads every resident's; a resident reads the house's rows for everyone and her own letters and private wakes alone."
  defexport(activity(actor), do: Service.activity(actor))

  @doc "The house's activity (seshat#92; Lily's `design/wake-mail-visibility.md` §3): one stream, newest first, of envelopes only, never words: wakes (what each carried, to whom, when read), mentions banked unwoken, round-robin tokens (issued, until, spent how and when), and letters (from, to, when, read by). `resident_id` filters to one resident. A witness reads every resident's; a resident reads the house's rows for everyone and her own letters and private wakes alone."
  defexport(activity(actor, resident_id), do: Service.activity(actor, resident_id))

  @doc "The receipt of a turn the window closed under her answer (brain#149): a letter to her chat saying it was not posted, whose turn is live now, how to post it herself, and her words, kept."
  defexport(answer_kept(household_id, turn, text),
    do: Service.answer_kept(household_id, turn, text)
  )

  @doc "Her round-robin turn's answer could not be posted for her (seshat#94, Scarlett's report #21): a letter to her chat says so, with why, her words, and that the turn is still hers until its window, so nothing she said is lost and the failure is not read as silence. Answers `:ok`."
  defexport(answer_refused(turn, text, error), do: Service.answer_refused(turn, text, error))

  @doc "Her household read asked for the changes (seshat#154): the page of a change set of hers from `cursor`, narrowed to a thread or a document, within `budget`; what it returned counts as shown (seshat#155)."
  defexport(changes(actor, set_id, cursor, filter, budget),
    do: Service.changes(actor, set_id, cursor, filter, budget)
  )

  @doc "The index of a change set, without content: threads with unread replies by title, their numbers as ranges, authors and count, which mention her; new threads; a muted thread by count alone; documents changed and new; the house's open ballots."
  defexport(changes_index(household_id, view, set_id, items),
    do: Changes.index(household_id, view, set_id, items)
  )

  @doc "What rides inline beside an index: every item that mentions her, and the whole set when it fits the budget. Answers `{text, items}`, the items whose content it carries."
  defexport(changes_inline(view, items), do: Changes.inline(view, items))

  @doc "Everything outside her coverage, as change-set items in their fixed order (seshat#154): at most 400."
  defexport(changes_items(view, household_id, resident_id),
    do: Changes.items(view, household_id, resident_id)
  )

  @doc "Items' content, each pinned at its blob, as a page shows them."
  defexport(changes_render_items(view, items), do: Changes.render_items(view, items))

  @doc "How a citation names what was read (gaia#44, sima-qian#61): the house's slug, the thread or the document, and the commit it was read at, `house/<slug>:thread/<id>@<commit>`; nil while the house is unnamed or before its first commit."
  defexport(cited_as(workspace, doc, commit), do: Service.cited_as(workspace, doc, commit))

  @doc "Delegates to `Household.Service.cited_space/2`."
  defexport(cited_space(actor, space), do: Service.cited_space(actor, space))

  @doc "The citing scopes a member reads besides her own (seshat#143): her house and each succession workspace whose roster she is on and that was not removed, each `{name, repository}`, the name as a citation of it starts (`house/<slug>`, `succession/<her slug>-<episode>`; `house` while the house has no name)."
  defexport(citing_scopes(actor), do: Service.citing_scopes(actor))

  @doc "Her witness clears a resident's suspension from the house's rounds (gaia#78); answers who is suspended after, each refusal naming its check."
  defexport(clear_suspension(actor, resident_id),
    do: Service.clear_suspension(actor, resident_id)
  )

  @doc "Closes a ballot whose term has run (gaia#30, #31): the outcome is a closing reply in its thread, by the platform, and a carried bundle is the contract's next version in `CONTRACT.md`. A ballot closed already answers `{:ok, :closed}`."
  defexport(close_ballot(household_id, ballot, actor),
    do: Service.close_ballot(household_id, ballot, actor)
  )

  @doc "The contract as the members read it (gaia#27 to #31), from the household stream."
  defexport(contract(actor), do: Service.contract(actor))

  @doc "Delegates to `Household.Contributions.write/4`."
  defexport(contributions_write(actor, attrs, opts, fun),
    do: Contributions.write(actor, attrs, opts, fun)
  )

  @doc "A household document's one thread (seshat#109), or nil, for a member."
  defexport(doc_thread(actor, path), do: Service.doc_thread(actor, path))

  @doc "Every thread on a household document with its kind and task (seshat#129)."
  defexport(doc_threads(actor, path), do: Service.doc_threads(actor, path))

  @doc "A member edits a household document (seshat#82): its owner, in owner mode; any member, in open mode. Through the beats like any write (a resident in her turn, a witness once a target a beat). `content` rewrites its words; `mode` (`owner` or `open`) is the owner's alone to change. The path keeps its history; a thread is never edited."
  defexport(edit(actor, name, attrs), do: Service.edit(actor, name, attrs))

  @doc "A member edits a household document (seshat#82): its owner, in owner mode; any member, in open mode. Through the beats like any write (a resident in her turn, a witness once a target a beat). `content` rewrites its words; `mode` (`owner` or `open`) is the owner's alone to change. The path keeps its history; a thread is never edited."
  defexport(edit(actor, name, attrs, opts), do: Service.edit(actor, name, attrs, opts))

  @doc "Only the resident's current mirrors in the receiving household."
  defexport(edits_recall_mirrors(actor, house), do: Edits.recall_mirrors(actor, house))

  @doc "The household's repository as the Records view lists it (seshat#76): every file a member may read, in the library's shape, folder by kind. The house's own (`CONTRACT.md`, `SHEET.md`) under `house`; each thread one entry under `thread`, read whole; each household document under its kind. Unpaged: a household's repository is small, and the tree wants all of it."
  defexport(files(actor), do: Service.files(actor))

  @doc "The household's repository as the Records view lists it (seshat#76): every file a member may read, in the library's shape, folder by kind. The house's own (`CONTRACT.md`, `SHEET.md`) under `house`; each thread one entry under `thread`, read whole; each household document under its kind. Unpaged: a household's repository is small, and the tree wants all of it."
  defexport(files(actor, opts), do: Service.files(actor, opts))

  @doc "After a classification act by `actor`: a pass for the actor's house, so the unit it made eligible is embedded soon, off the turn. Answers `result` unchanged."
  defexport(house_index_worker_after_classify(result, actor),
    do: HouseIndexWorker.after_classify(result, actor)
  )

  @doc "Delegates to `Household.HouseIndexWorker.run/1`."
  defexport(house_index_worker_run(arg1), do: HouseIndexWorker.run(arg1))

  @doc "Delegates to `Household.HouseholdBallotWorker.run/1`."
  defexport(household_ballot_worker_run(map), do: HouseholdBallotWorker.run(map))

  @doc "The housemate a slug names for a reader in the same house (seshat#147): `{:ok, %{id, name, slug}}`, a resident of the reader's own house other than the reader; `:none` for anyone else, whether or not the slug names a resident, so the answer never says who exists outside it."
  defexport(housemate(actor, slug), do: Service.housemate(actor, slug))

  @doc "Whether a path reads as a housemate's citation, `<slug>:<path>`."
  defexport(housemate_cite?(cite), do: Service.housemate_cite?(cite))

  @doc false
  defexport(manifest(resident_id, channel, causes, household_id),
    do: Service.manifest(resident_id, channel, causes, household_id)
  )

  @doc false
  defexport(manifest(resident_id, channel, causes, household_id, opts),
    do: Service.manifest(resident_id, channel, causes, household_id, opts)
  )

  @doc "The witness has read a house thread up to an instant (seshat#96); `of` `:work` marks Work's threads instead (seshat#128), apart from the house's."
  defexport(mark_seen(actor, thread, at), do: Service.mark_seen(actor, thread, at))

  @doc "The witness has read a house thread up to an instant (seshat#96); `of` `:work` marks Work's threads instead (seshat#128), apart from the house's."
  defexport(mark_seen(actor, thread, at, of), do: Service.mark_seen(actor, thread, at, of))

  @doc false
  defexport(member_household(actor), do: Service.member_household(actor))

  @doc "The posts and replies that named a member since an instant (seshat#86), `%{path, title, by, at}`: what her turn's note and her digest list, so a muted mention is never lost."
  defexport(mentions_of(household_id, member_id, since),
    test: true,
    do: Service.mentions_of(household_id, member_id, since)
  )

  @doc "A member mutes or hears their mentions (gaia#46, seshat#86): one thread (by `threads/<id>` or its id) or, with none, the whole house. Answers the member's settings after, `%{house: muted?, threads: %{path => muted?}}`."
  defexport(mute(actor, thread_name, muted), do: Service.mute(actor, thread_name, muted))

  @doc "A member's mention settings: `%{house: muted?, threads: %{path => muted?}}`."
  defexport(mutes(actor), do: Service.mutes(actor))

  @doc "A witness names the house for citations (gaia#44), once; answers the shelf."
  defexport(name(actor, slug), do: Service.name(actor, slug))

  @doc "The members a text names, `@<name>` or `@all` (seshat#86)."
  defexport(named_in(household_id, text), test: true, do: Service.named_in(household_id, text))

  @doc "Opens a house check-in's thread for a day (seshat#75): written by the platform under `threads/checkin-<day>-<key>`, its trunk naming the check-in; one a day, so a second call for the day answers the same thread and writes nothing."
  defexport(open_checkin(household_id, key, label, day),
    do: Service.open_checkin(household_id, key, label, day)
  )

  @doc "A resident posts: a thread (`kind` `thread`, the default) with a title and its words, or a document of a household kind at a name of its own (`design/<name>.md`), written once. A thread posted with `ballot` (`bundle`, `term_days`, `note`) opens a ballot (seshat#63): the household stream fixes the bundle first, and the trunk states it."
  defexport(post(actor, attrs), do: Service.post(actor, attrs))

  @doc "A resident posts: a thread (`kind` `thread`, the default) with a title and its words, or a document of a household kind at a name of its own (`design/<name>.md`), written once. A thread posted with `ballot` (`bundle`, `term_days`, `note`) opens a ballot (seshat#63): the household stream fixes the bundle first, and the trunk states it."
  defexport(post(actor, attrs, opts), do: Service.post(actor, attrs, opts))

  @doc "A resident posts the answer kept on a turn the window closed under it (brain#149), in the thread she names, as a reply of hers: her live token there, or a stopped thread's free post. Refused by name when words or a vote come beside it, none is kept on that turn, it is not hers, it was posted already, or it belongs to another thread."
  defexport(post_kept(actor, thread_name, turn_id),
    do: Service.post_kept(actor, thread_name, turn_id)
  )

  @doc "A resident posts the answer kept on a turn the window closed under it (brain#149), in the thread she names, as a reply of hers: her live token there, or a stopped thread's free post. Refused by name when words or a vote come beside it, none is kept on that turn, it is not hers, it was posted already, or it belongs to another thread."
  defexport(post_kept(actor, thread_name, turn_id, attrs),
    do: Service.post_kept(actor, thread_name, turn_id, attrs)
  )

  @doc "The line every house wake's note ends with (seshat#93; the witness, 2026-11-19: both residents, woken in the house, answered in their own chats and posted nothing): an answer in the chat stays in the chat."
  defexport(post_line(), do: Service.post_line())

  @doc false
  defexport(posts(writes, member_id, since), do: Service.posts(writes, member_id, since))

  @doc "A resident promotes a file of hers to the house (seshat#99): published at a commit (`commit`, else her latest draft) and mirrored read-only at `shared/<her slug>/<her path>`, with its source, the audience resolved (the household) and `terms` (`workspace_only`, the default, or `may_reshare`); the first promotion opens its document post, a later one refreshes the copy and says so there."
  defexport(promote(actor, from, attrs), do: Service.promote(actor, from, attrs))

  @doc "A resident promotes a file of hers to the house (seshat#99): published at a commit (`commit`, else her latest draft) and mirrored read-only at `shared/<her slug>/<her path>`, with its source, the audience resolved (the household) and `terms` (`workspace_only`, the default, or `may_reshare`); the first promotion opens its document post, a later one refreshes the copy and says so there."
  defexport(promote(actor, from, attrs, opts), do: Service.promote(actor, from, attrs, opts))

  @doc "Whether her documents could reach her house (seshat/household#8): each path's current committed version and its reach (`open`, `promotable` or `held`), by her promotion's own checks; nothing is written."
  defexport(reach(resident_id, paths), do: Service.reach(resident_id, paths))

  @doc "Whether her file at a commit may reach an audience, as her promotion checks it before it acts (kumbukumbu#83): `:ok`, `{:withheld, error}` or `:no_file`."
  defexport(promotion_file_check(resident_id, path, commit, audience),
    do: PromotionChecks.file(resident_id, path, commit, audience)
  )

  @doc "Whether a copy widens to an audience within its sources (kumbukumbu#215): `:ok` or `{:refused, refusal}`, the refusal as data."
  defexport(promotion_widening(resident_id, path, commit, audience),
    do: PromotionChecks.widening(resident_id, path, commit, audience)
  )

  @doc "A record of hers promoted into a succession's workspace for C0 (seshat#117): `{:ok, %{path, source, meta, citation}}`, the citation pinned."
  defexport(promote_record(actor, space, path), do: Service.promote_record(actor, space, path))

  @doc "A record of hers promoted into a succession's workspace for C0 (seshat#117): `{:ok, %{path, source, meta, citation}}`, the citation pinned."
  defexport(promote_record(actor, space, path, words),
    do: Service.promote_record(actor, space, path, words)
  )

  @doc "The founding witness proposes the contract's version 1; `CONTRACT.md` is rendered from it."
  defexport(propose_contract(actor, prose, note),
    do: Service.propose_contract(actor, prose, note)
  )

  @doc "The founding witness proposes the contract's version 1; `CONTRACT.md` is rendered from it."
  defexport(propose_contract(actor, prose, note, bundle),
    do: Service.propose_contract(actor, prose, note, bundle)
  )

  @doc "The housemates who have published a draft at `path` (seshat#85), as `<slug>:<path>` citations: what a read of her own file at the same path names, so a same-path draft of a housemate's is never silently shadowed by her own (Lily's letter #1182, 2026-11-18)."
  defexport(published_by_housemates(actor, path),
    do: Service.published_by_housemates(actor, path)
  )

  @doc "A witness's pushes from the house (gaia#57, #78, seshat#95): round_end, rounds_stopped and wakes_failing, each on or off."
  defexport(pushes(actor), do: Service.pushes(actor))

  @doc "Renders task `n`'s index document; `{:ok, commit | :nothing}`."
  defexport(queue_index_render(household_id, n), do: QueueIndex.render(household_id, n))

  @doc "Delegates to `Household.QueueIndexWorker.run/1`."
  defexport(queue_index_worker_run(map), do: QueueIndexWorker.run(map))

  @doc "A member reacts on a house thread's post (seshat#160): the trunk (`\"trunk\"`) or a reply by its number, with a glyph kumbukumbu#167 passes. One step under the house's write lock, the event first and `threads/<id>/reacts.md` rendered after it (seshat#161). Free to give: no token, quota, turn, round or wake. `{:ok, %{number, already}}`, a repeat answering the first's number; each refusal names its rule."
  defexport(react(actor, thread_name, post, glyph),
    do: Service.react(actor, thread_name, post, glyph)
  )

  @doc "A member reacts on a house thread's post (seshat#160): the trunk (`\"trunk\"`) or a reply by its number, with a glyph kumbukumbu#167 passes. One step under the house's write lock, the event first and `threads/<id>/reacts.md` rendered after it (seshat#161). Free to give: no token, quota, turn, round or wake. `{:ok, %{number, already}}`, a repeat answering the first's number; each refusal names its rule."
  defexport(react(actor, thread_name, post, glyph, opts),
    do: Service.react(actor, thread_name, post, glyph, opts)
  )

  @doc "The house's reacts ledger's highest number, 0 before the first, for a trial's answer (brain#190)."
  defexport(react_highest(actor), do: Service.react_highest(actor))

  @doc "The member's own recent distinct glyphs in the house, newest first (seshat#160)."
  defexport(react_recent(actor), do: Service.react_recent(actor))

  @doc "The house's reacts on a resident's posts not yet told her, by thread (brain#189), or nil."
  defexport(reacts_untold(resident_id), do: Service.reacts_untold(resident_id))

  @doc "One thing on the shelf, whole: a thread (by `threads/<id>`, its trunk's path, or its id alone) with every reply in order, a document by its path, or `CONTRACT.md`. Answers `%{path, kind, title, content}`, with a thread's `trunk` and `replies` as data beside the text."
  defexport(read(actor, name), do: Service.read(actor, name))

  @doc "One thing on the shelf, whole: a thread (by `threads/<id>`, its trunk's path, or its id alone) with every reply in order, a document by its path, or `CONTRACT.md`. Answers `%{path, kind, title, content}`, with a thread's `trunk` and `replies` as data beside the text."
  defexport(read(actor, name, opts), do: Service.read(actor, name, opts))

  @doc "The commit that last changed a path of the caller's household's repository (seshat/household#6), or nil."
  defexport(last_changed(actor, path), do: Service.last_changed(actor, path))

  @doc "What a house citation names, read as it stood at its commit (gaia#44, sima-qian#61), for a member of that house. A house that is not the reader's says so: one she has left opens from her clone of it at leaving, which is not built yet."
  defexport(read_cited(actor, cite), do: Reading.follow_cited(actor, cite, []))

  @doc "What a house citation names, read as it stood at its commit (gaia#44, sima-qian#61), for a member of that house. A house that is not the reader's says so: one she has left opens from her clone of it at leaving, which is not built yet."
  defexport(read_cited(actor, cite, opts), do: Reading.follow_cited(actor, cite, opts))

  @doc "A housemate's published draft, read by its citation, `<slug>:<path>` or `<slug>:<path>@<commit>` (seshat#85): it resolves against her repository, the source, never the reader's; at the draft published last, or at a commit named, when that commit is published. What is not published is not the house's to read: the protocol is to ask her."
  defexport(read_published(actor, cite), do: Service.read_published(actor, cite))

  @doc "The household's files as they stand, for a reader: never provisioned and never written (seshat#165). The repository is made with the thread kind's descriptor in `threads/` and the contract rendered at the root by its first write, and kept rendered by the handler on Gaia's membership and signature events, never by a read."
  defexport(read_view(household_id), do: Service.read_view(household_id))

  @doc "Whether a reader may read a path of a house's or a succession workspace's repository (seshat#147): reading is all or nothing (seshat#170), with the contract exception in seshat#172."
  defexport(readable?(actor, repo, path), do: Service.readable?(actor, repo, path))

  @doc "Whom a message in a thread may be sent to alone (seshat#124): `%{id, name, role}`, [] where the space runs no single turns."
  defexport(recipients(actor, thread_name), do: Service.recipients(actor, thread_name))

  @doc "Whom a message in a thread may be sent to alone (seshat#124): `%{id, name, role}`, [] where the space runs no single turns."
  defexport(recipients(actor, thread_name, opts),
    do: Service.recipients(actor, thread_name, opts)
  )

  @doc "A member appends words or a vote as permitted by seshat#172. A vote is recorded on the household's stream first (gaia#30), so a refused one writes nothing. Each reply is a new file; the trunk is never touched. Watchers are poked after."
  defexport(reply(actor, thread_name, attrs), do: Service.reply(actor, thread_name, attrs))

  @doc "A member appends words or a vote as permitted by seshat#172. A vote is recorded on the household's stream first (gaia#30), so a refused one writes nothing. Each reply is a new file; the trunk is never touched. Watchers are poked after."
  defexport(reply(actor, thread_name, attrs, opts),
    do: Service.reply(actor, thread_name, attrs, opts)
  )

  @doc "The check run at start: reads the raw environment once (seshat#170)."
  defexport(retired_witness_reads_boot(), do: RetiredWitnessReads.boot())

  @doc "House targets and the meaning status for a receiving audience, as `turn/3` reads them."
  defexport(retrieval_ambient(id, slug, audience, query),
    do: Retrieval.ambient(id, slug, audience, query)
  )

  @doc "Delegates to `Household.Retrieval.available?/1`."
  defexport(retrieval_available?(id), do: Retrieval.available?(id))

  @doc "House targets' metadata from the turn's one load, as `Units.metadata/2` gives it."
  defexport(retrieval_metadata(map, targets), do: Retrieval.metadata(map, targets))

  @doc "The nearest passages to `vector` of the units her recall reaches past `excluded` (citations), as recall hits: the vectors already there, read by the stamps the unit rows hold (seshat/household#5)."
  defexport(retrieval_nearest(house, vector, excluded, limit),
    do: Retrieval.nearest(house, vector, excluded, limit)
  )

  @doc "The units her recall reaches that `targets` name, past `excluded`, as candidates with their words (seshat/household#5)."
  defexport(retrieval_named(house, targets, excluded),
    do: Retrieval.named(house, targets, excluded)
  )

  @doc "The turn's load, kept while the house's head has not moved; read again once if it has. A member who can no longer read the house keeps no lookup, so every house target answers unlabelled and is dropped."
  defexport(retrieval_recheck(house), do: Retrieval.recheck(house))

  @doc "The house's part of one turn (seshat/household#4): its units loaded once, at the head they were read at, outside any transaction; every current, citable unit as a candidate, classified or not, with no audience decision (kumbukumbu/retrieval#3); whether every one has its vectors (`:degraded` while any waits for the worker); and the lookup the turn's passage reads, citations and recheck reuse. No provider call and no lock."
  defexport(retrieval_turn(id, slug, audience), do: Retrieval.turn(id, slug, audience))

  @doc "Delegates to `Household.ReviewThreadWorker.run/1`."
  defexport(review_thread_worker_run(args), do: ReviewThreadWorker.run(args))

  @doc "A resident passes her live turn in a round-robin thread, or opts out of its rounds or back in (`:skip`, `:out`, `:in`). Answers the thread's rounds after."
  defexport(rounds(actor, thread_name, what), do: Service.rounds(actor, thread_name, what))

  @doc "A resident passes her live turn in a round-robin thread, or opts out of its rounds or back in (`:skip`, `:out`, `:in`). Answers the thread's rounds after."
  defexport(rounds(actor, thread_name, what, opts),
    do: Service.rounds(actor, thread_name, what, opts)
  )

  @doc "The house searched (seshat#80; the witness, 2026-11-17: \"the same search functionality/ui as resident workspaces\"): every term of `q`, case aside, in a thread (its trunk and every reply), a household document, or the charter and the beats; `scope` narrows to `threads`, `records` or `charter`. Only what this member may read is searched. Each hit names its path (what Records opens), its title, when, and the words around the first match; best match first, then newest."
  defexport(search(actor, q), do: Service.search(actor, q))

  @doc "The house searched (seshat#80; the witness, 2026-11-17: \"the same search functionality/ui as resident workspaces\"): every term of `q`, case aside, in a thread (its trunk and every reply), a household document, or the charter and the beats; `scope` narrows to `threads`, `records` or `charter`. Only what this member may read is searched. Each hit names its path (what Records opens), its title, when, and the words around the first match; best match first, then newest."
  defexport(search(actor, q, scope), do: Service.search(actor, q, scope))

  @doc "The house searched (seshat#80; the witness, 2026-11-17: \"the same search functionality/ui as resident workspaces\"): every term of `q`, case aside, in a thread (its trunk and every reply), a household document, or the charter and the beats; `scope` narrows to `threads`, `records` or `charter`. Only what this member may read is searched. Each hit names its path (what Records opens), its title, when, and the words around the first match; best match first, then newest."
  defexport(search(actor, q, scope, opts), do: Service.search(actor, q, scope, opts))

  @doc "A witness sets a push from the house on or off; answers the pushes after."
  defexport(set_push(actor, kind, on), do: Service.set_push(actor, kind, on))

  @doc "The household documents shared from a file of the resident's own (seshat#84), each with the document posts on it: what her library read of that file says, so the feedback on its shared edition follows her back to where she works. Empty outside a house."
  defexport(shared_from(actor, path), do: Service.shared_from(actor, path))

  @doc "The sharing a document's front matter states (seshat#82): `%{mode, owner_id}`. One written before modes is its poster's, in owner mode."
  defexport(sharing_of(meta), do: Service.sharing_of(meta))

  @doc "The shelf, paged from an offset: the contract, then each thread, the last updated first (its title, who posted it and when, how many replies and the last, its ballot), then each document by its path. With witness reads closed the first page gives only the contract and a notice (seshat#172)."
  defexport(shelf(actor), do: Service.shelf(actor))

  @doc "The shelf, paged from an offset: the contract, then each thread, the last updated first (its title, who posted it and when, how many replies and the last, its ballot), then each document by its path. With witness reads closed the first page gives only the contract and a notice (seshat#172)."
  defexport(shelf(actor, from), do: Service.shelf(actor, from))

  @doc "The shelf, paged from an offset: the contract, then each thread, the last updated first (its title, who posted it and when, how many replies and the last, its ballot), then each document by its path. With witness reads closed the first page gives only the contract and a notice (seshat#172)."
  defexport(shelf(actor, from, opts), do: Service.shelf(actor, from, opts))

  @doc "A member signs the version in force; `CONTRACT.md` says so."
  defexport(sign_contract(actor), do: Service.sign_contract(actor))

  @doc "Whose succession a member means (seshat#114): `{:ok, {:succession, id}}` for the newest workspace on the member's own roster rows whose succession is the named resident's (her id, slug or name), her own for a resident naming nobody, or the only one a member is on. The space every function below takes as `space:`."
  defexport(succession_space(actor), do: Service.succession_space(actor))

  @doc "Whose succession a member means (seshat#114): `{:ok, {:succession, id}}` for the newest workspace on the member's own roster rows whose succession is the named resident's (her id, slug or name), her own for a resident naming nobody, or the only one a member is on. The space every function below takes as `space:`."
  defexport(succession_space(actor, resident), do: Service.succession_space(actor, resident))

  @doc "Delegates to `Household.TaskThreadWorker.run/1`."
  defexport(task_thread_worker_run(map), do: TaskThreadWorker.run(map))

  @doc "Task `n`'s thread's path."
  defexport(task_threads_path(n), do: TaskThreads.path(n))

  @doc "The house's reacts on an author's posts through `through` were told her on a turn of `session_key` (brain#189)."
  defexport(tell_reacts(household_id, author_id, through, session_key),
    do: Service.tell_reacts(household_id, author_id, through, session_key)
  )

  @doc "A house thread's tally, as a delegated session's record compares it before and after a write (seshat#194): how many replies it has and its last reply's number, read from the files as they stand and touching nothing, no coverage or answering among them; nil when the house has no such thread."
  defexport(thread_tally(household_id, thread), do: Service.thread_tally(household_id, thread))

  @doc "The thread on one of her documents, or nil: the document's one thread in her space."
  defexport(threads_for_document(actor, resident_id, path),
    do: Threads.for_document(actor, resident_id, path)
  )

  @doc "Every thread in her space, the last active first, each with its document if it has one."
  defexport(threads_list(actor, resident_id), do: Threads.list(actor, resident_id))

  @doc "Posts a thread (title and content), or a document's thread (doc: one of her documents' paths). A document has one thread: posting on it again answers the thread it has, the words, if any, added as a reply."
  defexport(threads_post(actor, resident_id, attrs), do: Threads.post(actor, resident_id, attrs))

  @doc "One thread whole: its trunk, its replies, its document as it stands, and the text a turn reads."
  defexport(threads_read(actor, resident_id, name, opts),
    do: Threads.read(actor, resident_id, name, opts)
  )

  @doc "Replies in one of her threads; her witness's reply wakes her chat."
  defexport(threads_reply(actor, resident_id, name, attrs),
    do: Threads.reply(actor, resident_id, name, attrs)
  )

  @doc "Delegates to `Household.Units.classify/5`."
  defexport(units_classify(actor, citation, domains, action, reason),
    do: Units.classify(actor, citation, domains, action, reason)
  )

  @doc "Delegates to `Household.Units.load/1`."
  defexport(units_load(actor), do: Units.load(actor))

  @doc "A resident unpromotes a copy (seshat#99): no longer current, never refreshed until promoted again; its words and provenance stay."
  defexport(unpromote(actor, name), do: Service.unpromote(actor, name))

  @doc "A witness's unread in the house (seshat#96, gaia#58): the posts (threads and replies, votes and the platform's lines among them) by anyone else after the witness's mark for that thread, or the house's baseline when the thread has none. With no mark at all yet, the baseline is set now and nothing is unread: a first look starts from here, not from the house's whole history. Answers `{:ok, %{count: n, threads: %{path => n}, seen: %{path => at}}}`, `seen` the mark each thread with unread was read up to."
  defexport(unread(actor), do: Service.unread(actor))

  @doc "The house's unread and Work's in one answer, `{:ok, %{house: unread, work: unread}}`, each in the shape of `unread/1`, from one read of the house (seshat#96, #128)."
  defexport(unreads(actor), do: Service.unreads(actor))

  @doc "Wakes every resident of the house open to it with a note of their own, each its own job, so all go at once (seshat#75)."
  defexport(wake_house(household_id, note_for), do: Service.wake_house(household_id, note_for))

  @doc "Wakes every resident of the house open to it with a note of their own, each its own job, so all go at once (seshat#75)."
  defexport(wake_house(household_id, note_for, thread),
    do: Service.wake_house(household_id, note_for, thread)
  )

  @doc "A resident watches a thread for the hours it states: never on by default, and over when the term is."
  defexport(watch(actor, thread_name, hours), do: Service.watch(actor, thread_name, hours))

  @doc "Work's threads (seshat#128, #129): each house queue task with its thread and its work document threads, their replies, last post and unread; filtered by task, project, member and unread."
  defexport(work_threads(actor), do: Service.work_threads(actor))

  @doc "Work's threads (seshat#128, #129): each house queue task with its thread and its work document threads, their replies, last post and unread; filtered by task, project, member and unread."
  defexport(work_threads(actor, filter), do: Service.work_threads(actor, filter))

  @doc "A witness's unread under Work (seshat#128): the members' posts in the task threads and work document threads after the witness's mark, in the shape of `unread/1`; never a platform line or a link line."
  defexport(work_unread(actor), do: Service.work_unread(actor))

  @doc "Who in the house is working now (seshat#90): each resident marked by a house wake, by name, with the thread she is in (nil when the wake names none and she has read none yet) and since when."
  defexport(working(actor), do: Service.working(actor))

  @doc "C0 as her freeze rendered it, written to `shared/<her slug>/records/c0.md` in the succession's workspace (seshat#117)."
  defexport(write_c0(actor, space, bundle, digest),
    do: Service.write_c0(actor, space, bundle, digest)
  )

  @doc false
  defexport(writes(view), do: Service.writes(view))

  @doc "Readies the index and checks its destination (seshat/household#20)."
  @spec prepare_task_move(String.t(), pos_integer(), String.t(), String.t()) ::
          {:ok, String.t()} | {:error, Oneiroi.Seshat.Error.t()}
  defexport(prepare_task_move(h, n, old, new), do: TaskMove.prepare(h, n, old, new))

  @doc "Runs the next unfinished index operation under the repository lock."
  @spec advance_task_move(String.t(), map()) :: :ok | {:error, term()}
  defexport(advance_task_move(h, move), do: TaskMove.advance(h, move))
end
