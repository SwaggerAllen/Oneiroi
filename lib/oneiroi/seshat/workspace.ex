defmodule Oneiroi.Seshat.Workspace do
  @moduledoc """
  A shared workspace as the house's code reads it (seshat#113): plain
  data, never a behaviour, so the library names no system that opens a
  workspace (a Seshat to Janus edge would close a cycle).

  The subsystem's facade (apsu#93): its siblings and the system's facade
  call it here; the work is `Workspace.Space`'s.
  """

  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.Seshat.Citations,
      Oneiroi.Seshat.Kinds,
      Oneiroi.Seshat.Library,
      Oneiroi.Seshat.Words,
      Oneiroi.SimaQian
    ],
    exports: [
      # oneiroi:allow unwrapped_export struct Household and Turns build and match: a workspace as the house reads it
      Space
    ]

  use Oneiroi.Subsystem, system: :seshat, slug: :workspace

  alias Oneiroi.Actor
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace.Core
  alias Oneiroi.Seshat.Workspace.Errors
  alias Oneiroi.Seshat.Workspace.Files
  alias Oneiroi.Seshat.Workspace.HouseCommitWorker
  alias Oneiroi.Seshat.Workspace.HouseRenderWorker
  alias Oneiroi.Seshat.Workspace.HouseUnits
  alias Oneiroi.Seshat.Workspace.Model
  alias Oneiroi.Seshat.Workspace.ModelImportWorker
  alias Oneiroi.Seshat.Workspace.Space
  alias Oneiroi.Seshat.Workspace.StepThreads
  alias Oneiroi.Seshat.Workspace.TaskPosts

  @doc "See `TaskPosts.since/3`."
  defexport(task_posts_since(household_id, task, since),
    do: TaskPosts.since(household_id, task, since)
  )

  @doc "A house document's draft now, its pin (seshat/turns#2): what a round's turn in its work document thread names; nil when it cannot be read."
  @spec doc_pin(String.t(), String.t()) :: String.t() | nil
  defexport(doc_pin(household_id, path),
    do:
      with %Space{} = w <- Space.keyed(household_id),
           {:ok, view} <- Core.read_view(w) do
        Files.doc_commit(view, path)
      else
        _unread -> nil
      end
  )

  @doc "See `TaskPosts.posted?/4`."
  defexport(task_posted_since?(household_id, thread, member, since),
    do: TaskPosts.posted?(household_id, thread, member, since)
  )

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Seshat.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The system's `config` registry (apsu#93): its settings, gathered by
  # `Oneiroi.Seshat.config/0`.
  def config do
    [
      # The house's files as events (seshat#162): one file an event, so
      # this bounds every event of a house's stream. The transfer's
      # proposal, 256 KiB, as SESHAT_DOCUMENT_BYTES; not measured.
      {:house_file_bytes, "SESHAT_HOUSE_FILE_BYTES",
       cast: :integer,
       default: "262144",
       tag: :bound,
       usage:
         "the most bytes one file written to a house's or a succession workspace's repository may hold (seshat#162), refused before the commit naming its path: each file is an event every subscription decodes; members' words are capped far under it, so only a platform render reaches it; a bound, not measured"}
    ]
  end

  @doc false
  # The system's `children` registry (apsu#93): its handlers and the house's read model, gathered by
  # `Oneiroi.Seshat.children/0`.
  def children,
    do: [
      # A removed succession workspace's read model rows (seshat#162).
      Oneiroi.Seshat.Workspace.Handlers.HouseSpaceRemoval,
      # The house's root renders, CONTRACT.md and WORKSPACE.md, after
      # their inputs change (seshat#165): eventual, from the log's
      # current end, never on a read.
      Oneiroi.Seshat.Workspace.Handlers.HouseRenders,
      # The house's read model (seshat#162): eventual, from the log's
      # current end; each space's files before it come by its import.
      Oneiroi.Seshat.Workspace.Projectors.HouseModel
    ]

  @doc false
  # The system's `oban_queues` registry (apsu#93): its queue and cron, gathered by
  # `Oneiroi.Seshat.oban_queues/0`.
  def oban_queues,
    do: [
      # The house's read model's one-time imports (seshat#163), one space
      # at a time; the sweep queues each space with none, off the boot
      # path, a new one included.
      {:seshat_house_model,
       concurrency: 1, cron: [{"*/5 * * * *", Oneiroi.Seshat.Workspace.ModelImportWorker}]}
    ]

  @doc false
  # The system's `ports` registry (apsu#93): the ports this subsystem
  # implements for a sibling, found by `Citations.Ports` at run time.
  def ports,
    do: [{Oneiroi.Seshat.Citations.WorkspacePort, Oneiroi.Seshat.Workspace.CitationPort}]

  @typedoc "A space's files as a reader or a writer opens them (`file_view/1`, `read_view/1`): its repository, its `path => blob sha` map or the read model's rows."
  @type view :: map()

  @typedoc "A space as a caller names it."
  @type space :: :house | {:succession, String.t()}

  @typedoc "A refusal, named."
  @type refusal :: {:error, term()}

  # ---- the member and the space (Workspace.Core) ----

  @doc "The workspace the actor works in (seshat#113, seshat#114): the house, or a succession's for a member on its roster alone."
  @spec for_actor(Actor.t()) :: {:ok, Space.t()} | refusal()
  defexport(for_actor(actor), do: Core.workspace(actor))

  @doc "The workspace the actor works in, in the space named: `:house` or `{:succession, id}`."
  @spec for_actor(Actor.t(), space()) :: {:ok, Space.t()} | refusal()
  defexport(for_actor(actor, space), do: Core.workspace(actor, space))

  @doc "Participation in a workspace (seshat#172). Only the charter paths use membership alone. Check the particular house again before delivery."
  @spec participate(Actor.t()) :: {:ok, Space.t()} | refusal()
  defexport(participate(actor), do: Core.participate(actor))

  @doc "Participation in a workspace (seshat#172). Only the charter paths use membership alone. Check the particular house again before delivery."
  @spec participate(Actor.t(), space()) :: {:ok, Space.t()} | refusal()
  defexport(participate(actor, space), do: Core.participate(actor, space))

  @doc "Whether a witness's account participates in the house of that household now, so a delivery to it may go."
  @spec deliver?(String.t(), String.t()) :: boolean()
  defexport(deliver?(household_id, account_id), do: Core.deliver?(household_id, account_id))

  @doc "The house's id for a member of it."
  @spec household_id(Actor.t()) :: {:ok, String.t()} | refusal()
  defexport(household_id(actor), do: Core.household(actor))

  @doc "The house's id for a member participating in it (seshat#172)."
  @spec member_household(Actor.t()) :: {:ok, String.t()} | refusal()
  defexport(member_household(actor), do: Core.member_household(actor))

  @doc "The citation scopes the actor reads: `{name, repository}` for the house it participates in and each succession workspace on its roster, none removed."
  @spec citing_scopes(Actor.t()) :: [{String.t(), term()}]
  defexport(citing_scopes(actor), do: Core.citing_scopes(actor))

  @doc "Whose succession a member means (seshat#114): `{:ok, {:succession, id}}` for the newest workspace not removed on the actor's own roster rows whose succession is the named resident's, else the actor's own or the only one."
  @spec succession_space(Actor.t(), String.t() | nil) ::
          {:ok, {:succession, String.t()}} | refusal()
  defexport(succession_space(actor, resident), do: Core.succession_space(actor, resident))

  @doc "Whether the actor may post, reply and react in the workspace (seshat#172): `:ok`, or the refusal naming why."
  @spec may_post(Actor.t(), Space.t()) :: :ok | refusal()
  defexport(may_post(actor, w), do: Core.may_post(actor, w))

  @doc "A commit's author for the actor (gaia#27): a resident by its name, a witness by whose witness it is, else the platform."
  @spec commit_author(Space.t(), Actor.t()) :: %{name: String.t(), email: String.t()}
  defexport(commit_author(w, actor), do: Core.author(w, actor))

  @doc "The line every house wake's note ends with (seshat#93): an answer in the chat stays in the chat."
  @spec post_line() :: String.t()
  defexport(post_line(), do: Core.post_line())

  @doc "A value as text: a string as it is, anything else inspected."
  @spec value_text(term()) :: String.t()
  defexport(value_text(v), do: Core.inspect_value(v))

  # ---- a member's read (seshat#166) ----

  @doc "A member's read of the house as one transaction (seshat#166): `fun` on the workspace, inside the transaction when the space answers from its rows, after it otherwise."
  @spec reading(Actor.t(), (Space.t() -> result)) :: result | refusal() when result: term()
  defexport(reading(actor, fun), do: Core.reading(actor, fun))

  @doc "A member's read of a space as one transaction (seshat#166): `fun` on the workspace, inside the transaction when the space answers from its rows, after it otherwise."
  @spec reading(Actor.t(), space(), (Space.t() -> result)) :: result | refusal()
        when result: term()
  defexport(reading(actor, space, fun), do: Core.reading(actor, space, fun))

  @doc "A thread list holds its projected head through the read (seshat/household#9)."
  @spec reading_list(Actor.t(), space(), (Space.t() -> result)) :: result | refusal()
        when result: term()
  defexport(reading_list(actor, space, fun), do: Core.reading_list(actor, space, fun))

  @doc "The contract's read as one transaction (seshat#166, seshat#172): by membership alone, the charter's read-off surface."
  @spec reading_contract(Actor.t(), (Space.t() -> result)) :: result | refusal()
        when result: term()
  defexport(reading_contract(actor, fun), do: Core.reading_contract(actor, fun))

  @doc "A write a read makes: inside `reading/2,3` made once the read's transaction has ended, in order; anywhere else, now."
  @spec after_reading((-> term())) :: :ok
  defexport(after_reading(write), do: Core.after_reading(write))

  # ---- provisioning and the root renders (seshat#165) ----

  @doc "The space's files as they stand, for a reader, by its workspace or its household's id: never provisioned and never written (seshat#165); an imported space's path map read only when asked (seshat#166)."
  @spec read_view(Space.t() | String.t()) :: {:ok, view()} | refusal()
  defexport(read_view(workspace), do: Core.read_view(workspace))

  @doc "Read a thread list and its commit from the same workspace revision (seshat/household#9)."
  @spec at_head(Space.t(), (map(), String.t() | nil -> result)) :: result | {:error, term()}
        when result: term()
  defexport(at_head(w, read), do: Files.at_head(w, read))

  @doc "The space provisioned, for a writer, by its workspace or its household's id: its kind's descriptor and `CONTRACT.md` (or `WORKSPACE.md`) written when missing or changed, then its files (seshat#165)."
  @spec provision_for_write(Space.t() | String.t()) :: {:ok, view()} | refusal()
  defexport(provision_for_write(workspace), do: Core.provision_for_write(workspace))

  @doc "The changes that write a kind's descriptor into its folder (seshat#51's `kind.json`) when it is missing or changed; none otherwise."
  @spec kind_descriptor(view(), map()) :: [tuple()]
  defexport(kind_descriptor(view, kind), do: Core.descriptor(view, kind))

  @doc "The changes that write the house's `CONTRACT.md` when it differs from what the rows say; none otherwise."
  @spec render_contract(view(), Space.t()) :: [tuple()]
  defexport(render_contract(view, w), do: Core.render_contract(view, w))

  # ---- the space's files (Workspace.Files) ----

  @doc "The space's files for a writer (seshat#113): an imported space's rows (seshat#162), else its repository's snapshot."
  @spec file_view(Space.t()) :: {:ok, view()} | refusal()
  defexport(file_view(w), do: Files.view(w))

  @doc "Runs `fun` on the space's files under the house's lock, the lock taken again by its holder running on in it."
  @spec under_lock(Space.t(), (view() -> result)) :: result | refusal() when result: term()
  defexport(under_lock(w, fun), do: Files.locked(w, fun))

  @doc "One commit under the writer's name (sima-qian#52), held to the seal (seshat#115) and the bound, recorded as events (seshat#162) and announced."
  @spec commit(view(), [tuple()], String.t(), map()) :: {:ok, String.t() | nil} | refusal()
  defexport(commit(view, changes, message, by),
    do: Files.commit(view, changes, message, by)
  )

  @doc "`commit/4`, each path in `keep` keeping the revision named there: a write that only classifies a unit (seshat/workspace#3)."
  @spec commit(view(), [tuple()], String.t(), map(), %{String.t() => String.t()}) ::
          {:ok, String.t() | nil} | refusal()
  defexport(commit(view, changes, message, by, keep),
    do: Files.commit(view, changes, message, by, keep)
  )

  @doc "The subject a commit that only classifies units is written with, for a reader of the history; nothing reads it to tell such a commit apart (seshat/workspace#3)."
  @spec classification_subject() :: String.t()
  defexport(classification_subject(), span: false, do: Files.classification_subject())

  @doc "Whether the space answers from its rows (seshat#162)."
  @spec imported?(Space.t()) :: boolean()
  defexport(imported?(w), do: Files.imported?(w))

  @doc "The view's `path => blob sha`, a lazy read view's read on its first ask."
  @spec file_shas(view()) :: %{String.t() => String.t()}
  defexport(file_shas(view), do: Files.files(view))

  @doc "A file's text in the view, nil when it has none."
  @spec file(view(), String.t()) :: String.t() | nil
  defexport(file(view, path), do: Files.file(view, path))

  @doc "Whether the view holds the path."
  @spec has_file?(view(), String.t()) :: boolean()
  defexport(has_file?(view, path), do: Files.has?(view, path))

  @doc "Which of `paths` the view holds."
  @spec present_paths(view(), [String.t()]) :: [String.t()]
  defexport(present_paths(view, paths), do: Files.present(view, paths))

  @doc "Reads the files together ahead of their reads, so a cold cache waits on a few batches rather than a round trip per file."
  @spec warm(view(), [String.t()]) :: :ok
  defexport(warm(view, paths), do: Files.warm(view, paths))

  @doc "The threads' files, trunks and replies, read together for a caller about to read them all."
  @spec warm_threads(view(), [String.t()]) :: :ok
  defexport(warm_threads(view, ids), do: Files.warm_threads(view, ids))

  @doc "The commit the view's space is at, nil before the first."
  @spec head(view()) :: {:ok, String.t() | nil} | refusal()
  defexport(head(view), do: Files.head(view))

  @doc "The view as it stood at a commit (seshat#164): from the rows where they know it, else the repository's tree at it."
  @spec at_commit(view(), String.t()) :: {:ok, view()} | refusal()
  defexport(at_commit(view, commit), do: Files.at_commit(view, commit))

  @doc "Each file's pin, `path => commit`, read with its bytes."
  @spec revisions(view()) :: %{String.t() => String.t()}
  defexport(revisions(view), do: Files.revisions(view))

  @doc "The commit that last changed a document: its draft (seshat#83)."
  @spec draft_commit(view(), String.t()) :: String.t() | nil
  defexport(draft_commit(view, path), do: Files.doc_commit(view, path))

  @doc "Every thread's id in the view."
  @spec thread_ids(view()) :: [String.t()]
  defexport(thread_ids(view), do: Files.thread_ids(view))

  @doc "The ids of the house's threads (seshat#128), never a task's."
  @spec house_thread_ids(view()) :: [String.t()]
  defexport(house_thread_ids(view), do: Files.house_thread_ids(view))

  @doc "The ids of the task threads and work document threads (seshat#128)."
  @spec work_thread_ids(view()) :: [String.t()]
  defexport(work_thread_ids(view), do: Files.work_thread_ids(view))

  @doc "A thread's trunk's front matter alone, `%{}` when it has no trunk."
  @spec trunk_meta(view(), String.t()) :: map()
  defexport(trunk_meta(view, thread), do: Files.trunk_meta(view, thread))

  @doc "A thread whole, `threads/<id>`: `{:ok, %{trunk: post, replies: [post]}}`, or the refusal naming it absent."
  @spec load_thread(view(), String.t()) :: {:ok, Words.thread()} | refusal()
  defexport(load_thread(view, thread), do: Files.load_thread(view, thread))

  @doc "The threads' listing summaries, their trunks and last replies read together first."
  @spec thread_summaries(view(), [String.t()], term()) :: [map()]
  defexport(thread_summaries(view, ids, ballots), do: Files.summaries(view, ids, ballots))

  @doc "The number the thread's next reply takes."
  @spec next_reply_number(view(), String.t()) :: pos_integer()
  defexport(next_reply_number(view, thread), do: Files.next_reply(view, thread))

  @doc "A new thread's id from its title: the day and the title's slug, numbered past any thread that has it."
  @spec fresh_thread_id(view(), String.t()) :: String.t()
  defexport(fresh_thread_id(view, title), do: Files.fresh_id(view, title))

  @doc "The document a document post is on (seshat#83), as it stands now: its path, its latest draft and its words; nil for any other thread."
  @spec posted_document(view(), Words.thread()) :: map() | nil
  defexport(posted_document(view, t), do: Files.posted_doc(view, t))

  @doc "The document posts on a document (seshat#83): where its feedback is."
  @spec discussed(view(), String.t()) :: [map()]
  defexport(discussed(view, path), do: Files.discussed(view, path))

  @doc "The documents on the shelf, each its listing row."
  @spec documents(view()) :: [map()]
  defexport(documents(view), do: Files.documents(view))

  @doc "The documents on the shelf as the tree lists them, `{kind, path, name}`, in the shelf's order, none of them read."
  @spec document_entries(view()) :: [{map(), String.t(), String.t()}]
  defexport(document_entries(view), do: Files.document_entries(view))

  @doc "One document's listing row, from its front matter."
  @spec document_row(view(), {map(), String.t(), String.t()}) :: map()
  defexport(document_row(view, entry), do: Files.document(view, entry))

  # ---- the read model (Workspace.Model, seshat#162) ----

  @doc "A commit's `seq` in the space, by its full sha or a short one (7 to 40 lower-case hex characters, sima-qian#89): `{:ok, seq}` when exactly one commit the model knows matches, else `:unknown` (none, more than one, or not a sha); the caller then reads Gitea (seshat#164)."
  @spec commit_seq(Space.t(), String.t()) :: {:ok, non_neg_integer()} | :unknown
  defexport(commit_seq(w, sha), do: Model.commit_seq(w, sha))

  @doc "The space's head as the model has it: `{:ok, %{sha, seq}}`, or `{:ok, nil}` when it holds none."
  @spec projected_head(Space.t()) :: {:ok, %{sha: String.t(), seq: non_neg_integer()} | nil}
  defexport(projected_head(w), do: Model.head(w))

  @doc "A file's whole text at the head, a post's or any other's, from the rows; nil when the head has no such file."
  @spec projected_file(Space.t(), String.t()) :: String.t() | nil
  defexport(projected_file(w, path), do: Model.file(w, path))

  @doc "Whether a file is other at the head than at the commit numbered `seq`: written by a later commit, or gone. A pinned read of a file so changed reads Gitea for that one file (seshat#164)."
  @spec file_changed_since?(Space.t(), String.t(), non_neg_integer()) :: boolean()
  defexport(file_changed_since?(w, path, seq), do: Model.file_changed_since?(w, path, seq))

  @doc "The documents on the shelf from the rows, in the shelf's order (the household kinds' order, then path), each `document_row/2`'s row: `kind, path, title, by, by_id, posted_at, edited_by, edited_by_id, edited_at, source, mode, terms, unpromoted_at`, read off its front matter. No bodies."
  @spec projected_documents(Space.t()) :: [map()]
  defexport(projected_documents(w), do: Model.documents(w))

  @doc "The threads on a document from the rows (seshat#83), `discussed/2`'s rows: `path, title, replies, thread_kind, task`, by path."
  @spec projected_discussed(Space.t(), String.t()) :: [map()]
  defexport(projected_discussed(w, doc_path), do: Model.discussed(w, doc_path))

  @doc "A thread whole from the rows, `threads/<id>`: `{:ok, %{trunk: post, replies: [post]}}`, `load_thread/2`'s shape, the replies in path order. A thread with no trunk is `Words.no_thread/1`'s refusal."
  @spec projected_thread(Space.t(), String.t()) ::
          {:ok, %{trunk: Model.post(), replies: [Model.post()]}} | refusal()
  defexport(projected_thread(w, thread), do: Model.thread(w, thread))

  @doc "A thread whole from the rows, `load_thread/2`'s shape. `at_seq: n` reads it as it stood at the commit numbered `n` (seshat#164): the posts written at or before it, since a thread only grows. A thread with no trunk (then) is `Words.no_thread/1`'s refusal."
  @spec projected_thread(Space.t(), String.t(), keyword()) ::
          {:ok, %{trunk: Model.post(), replies: [Model.post()]}} | refusal()
  defexport(projected_thread(w, thread, opts), do: Model.thread(w, thread, opts))

  @doc "A thread's `reacts.md` text (seshat#161): at the head when `at_seq` is nil, else as it stood at that commit (the revision with the greatest `seq` at or before it). Nil when there was none."
  @spec reacts_text(Space.t(), String.t(), non_neg_integer() | nil) :: String.t() | nil
  defexport(reacts_text(w, thread, at_seq), do: Model.reacts_text(w, thread, at_seq))

  @doc "The threads as a listing shows them: `which` is `:house` (house threads and house document threads, seshat#128), `:work` (a task's threads and work document threads) or `:all`. Last updated first (seshat#97), then by path. Each is a thread summary without the ballot (the caller's, from Gaia) and with `posters`, every poster's id."
  @spec thread_listing(Space.t(), :house | :work | :all) :: [Model.thread_row()]
  defexport(thread_listing(w, which), do: Model.threads(w, which))

  @doc "Every member's write on the house's shelf, `Writes.writes/1`'s rows: each house thread's trunk and each reply by a member, each document's posting and its last edit, those with an instant. A task's threads are never among them (seshat#128). No bodies."
  @spec writes(Space.t()) :: [Model.write()]
  defexport(writes(w), do: Model.writes(w))

  @doc "The members' writes in a task's threads and work document threads (seshat#128), `Writes.work_writes/1`'s rows: each trunk and reply with a member and an instant. No bodies."
  @spec work_writes(Space.t()) :: [Model.write()]
  defexport(work_writes(w), do: Model.work_writes(w))

  @doc "`writes/1` and `work_writes/1` together, `{writes, work_writes}`: the posts of both read at once."
  @spec writes_and_work_writes(Space.t()) :: {[Model.write()], [Model.write()]}
  defexport(writes_and_work_writes(w), do: Model.writes_and_work(w))

  @doc """
  What the house's search reads (seshat#80), as `Search` builds it today: for `scope` `"everything"` or `"threads"` each house thread (its trunk and replies' words, `at` its last reply's instant or its posting), for `"everything"` or `"records"` each document (its words without front matter, `at` its posting), and for `"everything"` or `"charter"` the charter (`CONTRACT.md` and `SHEET.md`, or a succession's `WORKSPACE.md`), whole. `by_ids` is who wrote it. A thread's `reacts.md` is never among them (seshat#161). Unscored and unfiltered: matching stays the caller's.
  """
  @spec search_rows(Space.t(), String.t()) :: [Model.search_row()]
  defexport(search_rows(w, scope), do: Model.search_rows(w, scope))

  # ---- the jobs, for their old names (Oneiroi.Seshat.RenamedWorkers) ----

  @doc "Records again a house commit whose events failed to record (seshat#162): `Workspace.HouseCommitWorker`'s job."
  @spec run_commit_record(map()) :: term()
  defexport(run_commit_record(args), do: HouseCommitWorker.run(args))

  @doc "Renders one space's root files (seshat#165): `Workspace.HouseRenderWorker`'s job."
  @spec run_root_render(map()) :: term()
  defexport(run_root_render(args), do: HouseRenderWorker.run(args))

  @doc "Imports one space's files once, or sweeps for the spaces with none (seshat#163): `Workspace.ModelImportWorker`'s job."
  @spec run_model_import(map()) :: term()
  defexport(run_model_import(args), do: ModelImportWorker.run(args))

  # ---- the space (Workspace.Space) ----

  @doc "The house's workspace by its household's id, read from Gaia as the house always was: its members, its name and its audience. A leaf, so any household module may build one without an edge up to the front. A workspace is itself."
  @spec house(String.t() | Space.t()) :: Space.t()
  defexport(house(w), do: Space.house(w))

  @doc "The house's workspace: its household's repository, members, name and audience."
  @spec house(String.t(), [map()], String.t() | nil, map()) :: Space.t()
  defexport(house(household_id, members, slug, audience),
    do: Space.house(household_id, members, slug, audience)
  )

  @doc "The workspace a house queue's key names (sunna#135): a succession's by its registry id, else the house's by its household's id, which is the key every house queue always had. For the queue's renders and threads, which act for the platform and check no member."
  @spec keyed(String.t()) :: Space.t()
  defexport(keyed(key), do: Space.keyed(key))

  @doc "Whether the actor is one of its members, a witness or a resident."
  @spec member?(Space.t(), Actor.t()) :: boolean()
  defexport(member?(workspace, actor), do: Space.member?(workspace, actor))

  @doc "The name the workspace uses for a member actor, or nil when it is not one."
  @spec member_name(Space.t(), Actor.t()) :: String.t() | nil
  defexport(member_name(workspace, actor), do: Space.member_name(workspace, actor))

  @doc "The name of a member by id alone, or nil."
  @spec name_of(Space.t(), String.t()) :: String.t() | nil
  defexport(name_of(workspace, id), do: Space.name_of(workspace, id))

  @doc "Whether it runs a piece of the house's machinery (`policy`)."
  @spec runs?(Space.t(), atom()) :: boolean()
  defexport(runs?(workspace, part), do: Space.runs?(workspace, part))

  @doc "The space it is, as a caller names it: `:house` or `{:succession, id}`."
  @spec space(Space.t()) :: :house | {:succession, String.t()}
  defexport(space(workspace), do: Space.space(workspace))

  @doc "A succession's workspace (seshat#114) from its Gaia registry row (gaia#61): its own repository, its roster as its members, named for her and the episode, its audience the workspace's own. Nil when there is no such workspace or it is no succession's."
  @spec succession(String.t()) :: Space.t() | nil
  defexport(succession(workspace_id), do: Space.succession(workspace_id))

  @doc "A succession's workspace from its row, roster, her slug and its audience."
  @spec succession(map(), [map()], String.t() | nil, map()) :: Space.t()
  defexport(succession(row, members, her_slug, audience),
    do: Space.succession(row, members, her_slug, audience)
  )

  # ---- a succession's step threads (Workspace.StepThreads, seshat#125) ----

  @doc "The steps a succession's workspace holds a thread for (seshat#126)."
  @spec steps_with_threads() :: [String.t()]
  defexport(steps_with_threads(), do: StepThreads.steps())

  @doc "Opens a step's thread in an open succession's workspace (seshat#125), its trunk the platform's: so the first thing said there has a thread to be said in. `:ok` when it is there already."
  @spec open_step_thread(String.t(), String.t()) :: :ok | {:error, term()}
  defexport(open_step_thread(workspace_id, step), do: StepThreads.open(workspace_id, step))

  @doc "Writes one platform line into a step's thread of a succession's workspace, opening the thread at its first: `entry` is `%{seq, kind, event, by, party, text}` and optionally `to_party`. Answers `:ok`, also when an entry with that `seq` is there already."
  @spec write_step_line(String.t(), String.t(), map()) :: :ok | {:error, term()}
  defexport(write_step_line(workspace_id, step, entry),
    do: StepThreads.write(workspace_id, step, entry)
  )

  @doc "A step's thread (seshat#125, janus/workspace#4) with its path, commit and entries oldest first, each numbered by its reply. Answers `%{entries: []}` when the workspace or the thread is absent."
  @spec step_thread_entries(String.t(), String.t()) :: map()
  defexport(step_thread_entries(workspace_id, step), do: StepThreads.entries(workspace_id, step))

  # ---- a house's units (Workspace.HouseUnits, seshat/household#5) ----

  @doc "The units of a house from its shelf documents and house threads, each classified by its own file's front matter (a legacy acts file standing in until it is migrated), in unit order, uncited."
  @spec house_units_build(String.t(), [map()], [map()], [map()]) :: [map()]
  defexport(house_units_build(house, acts, docs, threads),
    do: HouseUnits.units(house, acts, docs, threads)
  )

  @doc "What a classification act leaves in its unit's front matter (seshat/household#25)."
  @spec house_unit_classification(map()) :: map()
  defexport(house_unit_classification(act),
    span: false,
    do: HouseUnits.classification_of(act)
  )

  @doc "The houses whose rows still hold a legacy acts file, its migration owed (seshat/household#25)."
  @spec house_legacy_acts() :: [String.t()]
  defexport(house_legacy_acts(), do: Model.legacy_acts_houses())

  @doc "A unit with its citation under the house's name and its ledger reference."
  @spec house_unit_cite(map(), String.t() | nil) :: map()
  defexport(house_unit_cite(row, slug), span: false, do: HouseUnits.cite(row, slug))

  @doc "A unit's passages' key under the model and chunk bound in force."
  @spec house_unit_stamp(map()) :: String.t()
  defexport(house_unit_stamp(row), span: false, do: HouseUnits.stamp(row))

  @doc "A unit's words as its passages are cut."
  @spec house_unit_chunks(map()) :: [String.t()]
  defexport(house_unit_chunks(row), span: false, do: HouseUnits.chunks(row))

  @doc "The house's current units the targets name, as `Household.Units` builds them."
  @spec house_units_named(Space.t(), [String.t()]) :: [map()]
  defexport(house_units_named(w, targets), do: HouseUnits.named(w, targets))

  @doc "Her units of `kind` her recall reaches."
  @spec house_units_authored(String.t(), String.t(), String.t()) :: [map()]
  defexport(house_units_authored(house, id, kind), do: HouseUnits.authored(house, id, kind))

  @doc "The units her recall reaches at `paths` that she wrote, by path."
  @spec house_units_authored_at(String.t(), String.t(), [String.t()]) :: %{String.t() => [map()]}
  defexport(house_units_authored_at(house, id, paths),
    do: HouseUnits.authored_at(house, id, paths)
  )

  @doc "The stamps of the units her recall reaches past `excluded`: a query for the stored ones, and the computed ones."
  @spec house_units_stamps(String.t(), [String.t()]) :: {Ecto.Query.t(), [String.t()]}
  defexport(house_units_stamps(house, excluded), do: HouseUnits.stamps(house, excluded))

  @doc "How many units with words her recall reaches past `excluded`."
  @spec house_units_count(String.t(), [String.t()]) :: non_neg_integer()
  defexport(house_units_count(house, excluded), do: HouseUnits.count(house, excluded))

  @doc "The house's units by name."
  @spec house_units_by_unit(String.t(), [String.t()]) :: %{String.t() => map()}
  defexport(house_units_by_unit(house, units), do: HouseUnits.by_unit(house, units))

  @doc "Whether a unit her recall reaches waits for its passages; `waiting` answers for units stored under another basis."
  @spec house_units_waiting?(String.t(), ([map()] -> [map()])) :: boolean()
  defexport(house_units_waiting?(house, waiting), do: HouseUnits.waiting?(house, waiting))
end
