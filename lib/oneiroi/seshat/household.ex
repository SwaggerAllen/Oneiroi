defmodule Oneiroi.Seshat.Household do
  @moduledoc """
  The household's shelf (seshat#58 to #64): the documents and threads in
  the household's own repository (sima-qian#51), read and written by members
  as the charter permits (seshat#172), each write a commit under the writer's
  name (sima-qian#52). The personal library's grammar, pointed at another
  repository: post, reply, read.

  **Repo first.** The files are the record: a thread's trunk and every
  reply, the contract rendered as `CONTRACT.md` on each change, and a
  `kind.json` in each folder saying what its kind is (seshat#51's
  descriptor). The commit's author is the provenance; the household's
  stream (gaia#27 to #32) holds what only an aggregate can decide, the
  contract's versions, a ballot's bundle and votes, and the watch.

  **Appends, never rewrites** (seshat#59). A path is written once: a
  thread's trunk at its post, a reply as a new numbered file beside it,
  a document at its post. Two members replying at once write two files,
  so nothing is merged and nothing is locked but the moment git stages
  a commit, which one household's writes take in turn.

  **Who writes** (seshat#172). Witness posts, replies and reacts require
  write. Votes require vote. Both require read while residents belong.

  **The watch** (seshat#62). A reply by one member pokes every resident
  whose watch on that thread runs past now (gaia#32), the author aside:
  a house letter to that resident's Oneiroi chat from `the household`,
  naming the thread and the reply, never its words, which the tick wakes
  the chat for (sunna#49). Past the term, nothing is sent and nothing
  remains to undo.

  **Ballots** (seshat#63). A ballot is a thread whose trunk states its
  bundle, opened on the household stream before the trunk is written,
  so the bundle the members read is the one fixed there; a vote is a
  reply carrying `vote:`, recorded on the stream first so a second vote
  or a late one writes nothing. A job closes it at the instant its
  proposer's term ends; the outcome is a closing reply, and a carried
  bundle is the contract's next version, rendered into `CONTRACT.md`.

  **Where the code lives.** This module is the front: each public
  function hands off to the module that holds it, and its doc stays
  here. Each module below calls only those listed after it, so the
  list is the layering and there is no cycle to make:

  - `Household.Promotions`: `promote/3`, `unpromote/2` (seshat#99).
  - `Household.Work`: `work_threads/2`, `doc_threads/2` (seshat#128, #129).
  - `Household.Shelf`: `shelf/2`, `files/1`, `working/1`,
    `activity/2`, `name/2`.
  - `Household.Search`: `search/3`.
  - `Household.Reading`: `read/3`, `read_cited/2`, `cited_space/2`, `cited_as/3`.
  - `Household.Posts`: `post/2`.
  - `Household.Replies`: `reply/3`, `answer_refused/3`, `answer_kept/3`.
  - `Household.Edits`: `shared_from/2`, `sharing_of/1`, `edit/4`.
  - `Household.Housemates`: `read_published/2`,
    `published_by_housemates/2`, `housemate_cite?/1`.
  - `Household.Documents`: document posts and sharing modes, for
    `post/2` and `edit/4`.
  - `Household.TaskThreads`: a task's one thread, its platform lines and
    its link lines (seshat#128, #130, #131).
  - `Household.Rounds`: `rounds/3`, `post_kept/4`, `pushes/1`, `set_push/3`,
    `unread/1`, `mark_seen/3`.
  - `Household.Mentions`: `mute/3`, `mutes/1`, `named_in/2`,
    `mentions_of/3`, `watch/3`.
  - `Household.Contract`: `propose_contract/4`, `sign_contract/1`,
    `contract/1`, `close_ballot/3`.
  - `Household.Wakes`: `open_checkin/4`, `wake_house/3`, `manifest/5`.
  - `Household.Gate`: `posts/3`, `writes/1` (from `Household.Writes`); the
    sheet's part of the gate is `Household.SheetTurns`.
  - `Household.Changes`: `changes/5`, the index and the change sets.
  - `Household.Core`: `post_line/0`, `member_household/1`,
    `read_view/1`.
  - `Household.Files`: the repository's files, read and written, for
    everything above.
  """

  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Seshat,
      Oneiroi.Seshat.Citations,
      Oneiroi.Seshat.Library,
      Oneiroi.Seshat.Turns,
      Oneiroi.Seshat.Workspace,
      Oneiroi.SimaQian,
      Oneiroi.Sunna
    ],
    exports: [
      Changes,
      Contributions,
      Edits,
      Handlers.QueueIndex,
      HouseIndexWorker,
      HouseholdBallotWorker,
      QueueIndex,
      QueueIndexWorker,
      RetiredWitnessReads,
      Retrieval,
      ReviewThreadWorker,
      TaskThreadWorker,
      TaskThreads,
      Threads,
      Units
    ]

  alias Oneiroi.Seshat.Household.Changes
  alias Oneiroi.Seshat.Household.Contract
  alias Oneiroi.Seshat.Household.Documents
  alias Oneiroi.Seshat.Household.Edits
  alias Oneiroi.Seshat.Household.Housemates
  alias Oneiroi.Seshat.Household.Posts
  alias Oneiroi.Seshat.Household.Promotions
  alias Oneiroi.Seshat.Household.Reacts
  alias Oneiroi.Seshat.Household.Reading
  alias Oneiroi.Seshat.Household.Replies
  alias Oneiroi.Seshat.Household.Rounds
  alias Oneiroi.Seshat.Household.Search
  alias Oneiroi.Seshat.Household.Shelf
  alias Oneiroi.Seshat.Household.Work
  alias Oneiroi.Seshat.Turns.Gate
  alias Oneiroi.Seshat.Turns.Mentions
  alias Oneiroi.Seshat.Turns.Wakes
  alias Oneiroi.Seshat.Workspace.Core
  alias Oneiroi.Seshat.Workspace.Files

  @doc """
  The line every house wake's note ends with (seshat#93; the witness,
  2026-11-19: both residents, woken in the house, answered in their own
  chats and posted nothing): an answer in the chat stays in the chat.
  """
  defdelegate post_line(), to: Core

  @doc false
  defdelegate member_household(actor), to: Core

  @doc """
  The citing scopes a member reads besides her own (seshat#143): her
  house and each succession workspace whose roster she is on and that
  was not removed, each `{name, repository}`, the name as a citation of
  it starts (`house/<slug>`, `succession/<her slug>-<episode>`; `house`
  while the house has no name).
  """
  defdelegate citing_scopes(actor), to: Core

  @doc """
  Whose succession a member means (seshat#114): `{:ok, {:succession, id}}`
  for the newest workspace on the member's own roster rows whose
  succession is the named resident's (her id, slug or name), her own for
  a resident naming nobody, or the only one a member is on. The space
  every function below takes as `space:`.
  """
  defdelegate succession_space(actor, resident \\ nil), to: Core

  @doc """
  The household's files as they stand, for a reader: never provisioned
  and never written (seshat#165). The repository is made with the thread
  kind's descriptor in `threads/` and the contract rendered at the root
  by its first write, and kept rendered by the handler on Gaia's
  membership and signature events, never by a read.
  """
  defdelegate read_view(household_id), to: Core

  @doc """
  A house thread's tally, as a delegated session's record compares it
  before and after a write (seshat#194): how many replies it has and its
  last reply's number, read from the files as they stand and touching
  nothing, no coverage or answering among them; nil when the house has
  no such thread.
  """
  def thread_tally(household_id, thread) do
    with path when is_binary(path) <- Files.thread_path(to_string(thread)),
         {:ok, view} <- read_view(household_id),
         {:ok, t} <- Files.load_thread(view, path) do
      %{replies: length(t.replies), last: Files.last_reply(t)}
    else
      _none -> nil
    end
  end

  @doc """
  The shelf, paged from an offset: the contract, then each thread, the
  last updated first (its title, who posted it and when, how many replies and
  the last, its ballot), then each document by its path. With witness reads
  closed the first page gives only the contract and a notice (seshat#172).
  """
  defdelegate shelf(actor, from \\ 0, opts \\ []), to: Shelf

  @doc """
  The house searched (seshat#80; the witness, 2026-11-17: "the same
  search functionality/ui as resident workspaces"): every term of `q`,
  case aside, in a thread (its trunk and every reply), a household
  document, or the charter and the beats; `scope` narrows to `threads`,
  `records` or `charter`. Only what this member may read is searched.
  Each hit names its path (what Records opens), its title, when, and the
  words around the first match; best match first, then newest.
  """
  defdelegate search(actor, q, scope \\ "everything", opts \\ []), to: Search

  @doc """
  The household's repository as the Records view lists it (seshat#76):
  every file a member may read, in the library's shape, folder by kind.
  The house's own (`CONTRACT.md`, `SHEET.md`) under `house`; each thread
  one entry under `thread`, read whole; each household document under
  its kind. Unpaged: a household's repository is small, and the tree
  wants all of it.
  """
  defdelegate files(actor, opts \\ []), to: Shelf

  @doc """
  One thing on the shelf, whole: a thread (by `threads/<id>`, its trunk's
  path, or its id alone) with every reply in order, a document by its
  path, or `CONTRACT.md`. Answers `%{path, kind, title, content}`, with a
  thread's `trunk` and `replies` as data beside the text.
  """
  defdelegate read(actor, name, opts \\ []), to: Reading

  @doc "A household document's one thread (seshat#109), or nil, for a member."
  def doc_thread(%{} = actor, path) do
    with {:ok, w} <- Core.participate(actor),
         {:ok, view} <- Files.view(w),
         do: {:ok, Documents.doc_thread(view, path)}
  end

  @doc """
  Who in the house is working now (seshat#90): each resident marked by a
  house wake, by name, with the thread she is in (nil when the wake names
  none and she has read none yet) and since when.
  """
  defdelegate working(actor), to: Shelf

  @doc """
  The house's activity (seshat#92; Lily's `design/wake-mail-visibility.md`
  §3): one stream, newest first, of envelopes only, never words: wakes
  (what each carried, to whom, when read), mentions banked unwoken,
  round-robin tokens (issued, until, spent how and when), and letters
  (from, to, when, read by). `resident_id` filters to one resident. A
  witness reads every resident's; a resident reads the house's rows for
  everyone and her own letters and private wakes alone.
  """
  defdelegate activity(actor, resident_id \\ nil), to: Shelf

  @doc "A witness names the house for citations (gaia#44), once; answers the shelf."
  defdelegate name(actor, slug), to: Shelf

  @doc """
  What a house citation names, read as it stood at its commit (gaia#44,
  sima-qian#61), for a member of that house. A house that is not the
  reader's says so: one she has left opens from her clone of it at
  leaving, which is not built yet.
  """
  defdelegate read_cited(actor, cite, opts \\ []), to: Reading
  defdelegate cited_space(actor, space), to: Reading

  @doc """
  How a citation names what was read (gaia#44, sima-qian#61): the
  house's slug, the thread or the document, and the commit it was read
  at, `house/<slug>:thread/<id>@<commit>`; nil while the house is unnamed
  or before its first commit.
  """
  defdelegate cited_as(workspace, doc, commit), to: Reading

  @doc """
  A resident posts: a thread (`kind` `thread`, the default) with a
  title and its words, or a document of a household kind at a name of
  its own (`design/<name>.md`), written once. A thread posted with
  `ballot` (`bundle`, `term_days`, `note`) opens a ballot (seshat#63):
  the household stream fixes the bundle first, and the trunk states it.
  """
  defdelegate post(actor, attrs, opts \\ []), to: Posts

  @doc """
  A housemate's published draft, read by its citation, `<slug>:<path>`
  or `<slug>:<path>@<commit>` (seshat#85): it resolves against her
  repository, the source, never the reader's; at the draft published
  last, or at a commit named, when that commit is published. What is not
  published is not the house's to read: the protocol is to ask her.
  """
  defdelegate read_published(actor, cite), to: Housemates

  @doc """
  The housemates who have published a draft at `path` (seshat#85), as
  `<slug>:<path>` citations: what a read of her own file at the same path
  names, so a same-path draft of a housemate's is never silently
  shadowed by her own (Lily's letter #1182, 2026-11-18).
  """
  defdelegate published_by_housemates(actor, path), to: Housemates

  @doc """
  The housemate a slug names for a reader in the same house (seshat#147):
  `{:ok, %{id, name, slug}}`, a resident of the reader's own house other
  than the reader; `:none` for anyone else, whether or not the slug
  names a resident, so the answer never says who exists outside it.
  """
  defdelegate housemate(actor, slug), to: Housemates

  @doc """
  Whether a reader may read a path of a house's or a succession
  workspace's repository (seshat#147): reading is all or nothing
  (seshat#170), with the contract exception in seshat#172.
  """
  defdelegate readable?(actor, repo, path), to: Reading

  @doc "Whether a path reads as a housemate's citation, `<slug>:<path>`."
  defdelegate housemate_cite?(cite), to: Housemates

  @doc """
  The household documents shared from a file of the resident's own
  (seshat#84), each with the document posts on it: what her library read
  of that file says, so the feedback on its shared edition follows her
  back to where she works. Empty outside a house.
  """
  defdelegate shared_from(actor, path), to: Edits

  @doc """
  The sharing a document's front matter states (seshat#82): `%{mode,
  owner_id}`. One written before modes is its poster's, in owner mode.
  """
  defdelegate sharing_of(meta), to: Edits

  @doc """
  A member edits a household document (seshat#82): its owner, in owner
  mode; any member, in open mode. Through the beats like any write (a
  resident in her turn, a witness once a target a beat). `content`
  rewrites its words; `mode` (`owner` or `open`) is the owner's alone to
  change. The path keeps its history; a thread is never edited.
  """
  defdelegate edit(actor, name, attrs, opts \\ []), to: Edits

  @doc """
  A resident promotes a file of hers to the house (seshat#99): published
  at a commit (`commit`, else her latest draft) and mirrored read-only at
  `shared/<her slug>/<her path>`, with its source, the audience resolved
  (the household) and `terms` (`workspace_only`, the default, or
  `may_reshare`); the first promotion opens its document post, a later one
  refreshes the copy and says so there.
  """
  defdelegate promote(actor, from, attrs, opts \\ []), to: Promotions

  @doc "A resident unpromotes a copy (seshat#99): no longer current, never refreshed until promoted again; its words and provenance stay."
  defdelegate unpromote(actor, name), to: Promotions

  @doc "A record of hers promoted into a succession's workspace for C0 (seshat#117): `{:ok, %{path, source, meta, citation}}`, the citation pinned."
  defdelegate promote_record(actor, space, path, words \\ nil), to: Promotions

  @doc "C0 as her freeze rendered it, written to `shared/<her slug>/records/c0.md` in the succession's workspace (seshat#117)."
  defdelegate write_c0(actor, space, bundle, digest), to: Promotions

  @doc """
  A member appends words or a vote as permitted by seshat#172. A vote is recorded on the household's
  stream first (gaia#30), so a refused one writes nothing. Each reply is
  a new file; the trunk is never touched. Watchers are poked after.
  """
  defdelegate reply(actor, thread_name, attrs, opts \\ []), to: Replies

  @doc """
  A member reacts on a house thread's post (seshat#160): the trunk
  (`"trunk"`) or a reply by its number, with a glyph kumbukumbu#167
  passes. One step under the house's write lock, the event first and
  `threads/<id>/reacts.md` rendered after it (seshat#161). Free to give:
  no token, quota, turn, round or wake. `{:ok, %{number, already}}`, a
  repeat answering the first's number; each refusal names its rule.
  """
  defdelegate react(actor, thread_name, post, glyph, opts \\ []), to: Reacts

  @doc "The member's own recent distinct glyphs in the house, newest first (seshat#160)."
  defdelegate react_recent(actor), to: Reacts, as: :recent

  @doc "The house's reacts ledger's highest number, 0 before the first, for a trial's answer (brain#190)."
  defdelegate react_highest(actor), to: Reacts, as: :highest

  @doc "The house's reacts on a resident's posts not yet told her, by thread (brain#189), or nil."
  defdelegate reacts_untold(resident_id), to: Reacts, as: :untold

  @doc "The house's reacts on an author's posts through `through` were told her on a turn of `session_key` (brain#189)."
  defdelegate tell_reacts(household_id, author_id, through, session_key), to: Reacts, as: :tell

  @doc """
  Her round-robin turn's answer could not be posted for her (seshat#94,
  Scarlett's report #21): a letter to her chat says so, with why, her
  words, and that the turn is still hers until its window, so nothing she
  said is lost and the failure is not read as silence. Answers `:ok`.
  """
  defdelegate answer_refused(turn, text, error), to: Replies

  @doc """
  The receipt of a turn the window closed under her answer (brain#149):
  a letter to her chat saying it was not posted, whose turn is live now,
  how to post it herself, and her words, kept.
  """
  defdelegate answer_kept(household_id, turn, text), to: Replies

  @doc """
  Opens a house check-in's thread for a day (seshat#75): written by the
  platform under `threads/checkin-<day>-<key>`, its trunk naming the
  check-in; one a day, so a second call for the day answers the same
  thread and writes nothing.
  """
  defdelegate open_checkin(household_id, key, label, day), to: Wakes

  @doc "Wakes every resident of the house open to it with a note of their own, each its own job, so all go at once (seshat#75)."
  defdelegate wake_house(household_id, note_for, thread \\ nil), to: Wakes

  @doc false
  defdelegate manifest(resident_id, channel, causes, household_id, opts \\ []), to: Wakes

  @doc """
  A member mutes or hears their mentions (gaia#46, seshat#86): one
  thread (by `threads/<id>` or its id) or, with none, the whole house.
  Answers the member's settings after, `%{house: muted?, threads: %{path
  => muted?}}`.
  """
  defdelegate mute(actor, thread_name, muted), to: Mentions

  @doc "A member's mention settings: `%{house: muted?, threads: %{path => muted?}}`."
  defdelegate mutes(actor), to: Mentions

  @doc """
  A resident passes her live turn in a round-robin thread, or opts out
  of its rounds or back in (`:skip`, `:out`, `:in`). Answers the thread's
  rounds after.
  """
  defdelegate rounds(actor, thread_name, what, opts \\ []), to: Rounds

  @doc "Whom a message in a thread may be sent to alone (seshat#124): `%{id, name, role}`, [] where the space runs no single turns."
  defdelegate recipients(actor, thread_name, opts \\ []), to: Rounds

  @doc """
  A resident posts the answer kept on a turn the window closed under it
  (brain#149), in the thread she names, as a reply of hers: her live
  token there, or a stopped thread's free post. Refused by name when
  words or a vote come beside it, none is kept on that turn, it is not
  hers, it was posted already, or it belongs to another thread.
  """
  defdelegate post_kept(actor, thread_name, turn_id, attrs \\ %{}), to: Rounds

  @doc "A witness's pushes from the house (gaia#57, #78, seshat#95): round_end, rounds_stopped and wakes_failing, each on or off."
  defdelegate pushes(actor), to: Rounds

  @doc "A witness sets a push from the house on or off; answers the pushes after."
  defdelegate set_push(actor, kind, on), to: Rounds

  @doc "Her witness clears a resident's suspension from the house's rounds (gaia#78); answers who is suspended after, each refusal naming its check."
  defdelegate clear_suspension(actor, resident_id), to: Rounds

  @doc """
  A witness's unread in the house (seshat#96, gaia#58): the posts (threads
  and replies, votes and the platform's lines among them) by anyone else
  after the witness's mark for that thread, or the house's baseline when
  the thread has none. With no mark at all yet, the baseline is set now and
  nothing is unread: a first look starts from here, not from the house's
  whole history. Answers `{:ok, %{count: n, threads: %{path => n}, seen: %{path => at}}}`,
  `seen` the mark each thread with unread was read up to.
  """
  defdelegate unread(actor), to: Rounds

  @doc """
  The witness has read a house thread up to an instant (seshat#96); `of`
  `:work` marks Work's threads instead (seshat#128), apart from the house's.
  """
  defdelegate mark_seen(actor, thread, at, of \\ :house), to: Rounds

  @doc """
  A witness's unread under Work (seshat#128): the members' posts in the
  task threads and work document threads after the witness's mark, in
  the shape of `unread/1`; never a platform line or a link line.
  """
  defdelegate work_unread(actor), to: Rounds

  @doc """
  The house's unread and Work's in one answer, `{:ok, %{house: unread,
  work: unread}}`, each in the shape of `unread/1`, from one read of the
  house (seshat#96, #128).
  """
  defdelegate unreads(actor), to: Rounds

  @doc """
  Work's threads (seshat#128, #129): each house queue task with its
  thread and its work document threads, their replies, last post and
  unread; filtered by task, project, member and unread.
  """
  defdelegate work_threads(actor, filter \\ %{}), to: Work, as: :threads

  @doc "Every thread on a household document with its kind and task (seshat#129)."
  defdelegate doc_threads(actor, path), to: Work

  @doc "The members a text names, `@<name>` or `@all` (seshat#86)."
  defdelegate named_in(household_id, text), to: Mentions

  @doc """
  The posts and replies that named a member since an instant (seshat#86),
  `%{path, title, by, at}`: what her turn's note and her digest list, so
  a muted mention is never lost.
  """
  defdelegate mentions_of(household_id, member_id, since), to: Mentions

  @doc "A resident watches a thread for the hours it states: never on by default, and over when the term is."
  defdelegate watch(actor, thread_name, hours), to: Mentions

  @doc "The founding witness proposes the contract's version 1; `CONTRACT.md` is rendered from it."
  defdelegate propose_contract(actor, prose, note, bundle \\ nil), to: Contract

  @doc "A member signs the version in force; `CONTRACT.md` says so."
  defdelegate sign_contract(actor), to: Contract

  @doc "The contract as the members read it (gaia#27 to #31), from the household stream."
  defdelegate contract(actor), to: Contract

  @doc """
  Closes a ballot whose term has run (gaia#30, #31): the outcome is a
  closing reply in its thread, by the platform, and a carried bundle is
  the contract's next version in `CONTRACT.md`. A ballot closed already
  answers `{:ok, :closed}`.
  """
  defdelegate close_ballot(household_id, ballot, actor), to: Contract

  @doc """
  Her household read asked for the changes (seshat#154): the page of a
  change set of hers from `cursor`, narrowed to a thread or a document,
  within `budget`; what it returned counts as shown (seshat#155).
  """
  defdelegate changes(actor, set_id, cursor, filter, budget, audience \\ nil),
    to: Changes,
    as: :read

  @doc false
  defdelegate posts(writes, member_id, since), to: Gate

  @doc false
  defdelegate writes(view), to: Gate
end
