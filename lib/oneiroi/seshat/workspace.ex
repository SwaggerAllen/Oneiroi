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
      Oneiroi.SimaQian
    ],
    exports: [
      # oneiroi:allow unwrapped_export struct Household and Turns build and match: a workspace as the house reads it
      Space
    ]

  use Oneiroi.Subsystem, system: :seshat, slug: :workspace

  alias Oneiroi.Seshat.Workspace.Core
  alias Oneiroi.Seshat.Workspace.Files
  alias Oneiroi.Seshat.Workspace.HouseCommitWorker
  alias Oneiroi.Seshat.Workspace.HouseRenderWorker
  alias Oneiroi.Seshat.Workspace.Model
  alias Oneiroi.Seshat.Workspace.ModelImportWorker
  alias Oneiroi.Seshat.Workspace.Space
  alias Oneiroi.Seshat.Workspace.StepThreads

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

  @doc false
  defexport(core_after_reading(write), do: Core.after_reading(write))

  @doc false
  defexport(core_author(w, actor), do: Core.author(w, actor))

  @doc false
  defexport(core_citing_scopes(actor), do: Core.citing_scopes(actor))

  @doc false
  defexport(core_deliver?(household_id, account_id), do: Core.deliver?(household_id, account_id))

  @doc false
  defexport(core_descriptor(view, kind), do: Core.descriptor(view, kind))

  @doc false
  defexport(core_house(workspace), do: Core.house(workspace))

  @doc false
  defexport(core_household(actor), do: Core.household(actor))

  @doc false
  defexport(core_inspect_value(v), do: Core.inspect_value(v))

  @doc false
  defexport(core_may_post(actor, w), do: Core.may_post(actor, w))

  @doc false
  defexport(core_member_household(actor), do: Core.member_household(actor))

  @doc "Participation in a workspace (seshat#172). Only the charter paths use membership alone. Check the particular house again before delivery."
  defexport(core_participate(actor), do: Core.participate(actor))

  @doc "Participation in a workspace (seshat#172). Only the charter paths use membership alone. Check the particular house again before delivery."
  defexport(core_participate(actor, space), do: Core.participate(actor, space))

  @doc "The line every house wake's note ends with (seshat#93): an answer in the chat stays in the chat."
  defexport(core_post_line(), do: Core.post_line())

  @doc false
  defexport(core_provision_for_write(workspace), do: Core.provision_for_write(workspace))

  @doc false
  defexport(core_read_view(workspace), do: Core.read_view(workspace))

  @doc false
  defexport(core_reading(actor, space), do: Core.reading(actor, space))

  @doc false
  defexport(core_reading(actor, space, fun), do: Core.reading(actor, space, fun))

  @doc false
  defexport(core_reading_contract(actor, fun), do: Core.reading_contract(actor, fun))

  @doc false
  defexport(core_render_contract(view, w), do: Core.render_contract(view, w))

  @doc false
  defexport(core_succession_space(actor, resident), do: Core.succession_space(actor, resident))

  @doc false
  defexport(core_workspace(actor), do: Core.workspace(actor))

  @doc false
  defexport(core_workspace(actor, space), do: Core.workspace(actor, space))

  @doc false
  defexport(files_at_commit(view, commit), do: Files.at_commit(view, commit))

  @doc false
  defexport(files_blank(v), do: Files.blank(v))

  @doc false
  defexport(files_commit(view, changes, message, by),
    do: Files.commit(view, changes, message, by)
  )

  @doc false
  defexport(files_discussed(view, path), do: Files.discussed(view, path))

  @doc "Delegates to `Workspace.Files.doc_commit/2`."
  defexport(files_doc_commit(view, path), do: Files.doc_commit(view, path))

  @doc false
  defexport(files_document(view, arg), do: Files.document(view, arg))

  @doc false
  defexport(files_document_entries(view), do: Files.document_entries(view))

  @doc false
  defexport(files_documents(view), do: Files.documents(view))

  @doc false
  defexport(files_draft_at(sha), do: Files.draft_at(sha))

  @doc false
  defexport(files_file(view, path), do: Files.file(view, path))

  @doc false
  defexport(files_files(map), do: Files.files(map))

  @doc false
  defexport(files_fresh_id(view, title), do: Files.fresh_id(view, title))

  @doc false
  defexport(files_frontmatter(text), do: Files.frontmatter(text))

  @doc false
  defexport(files_has?(view, path), do: Files.has?(view, path))

  @doc false
  defexport(files_head(view), do: Files.head(view))

  @doc false
  defexport(files_house?(t), do: Files.house?(t))

  @doc false
  defexport(files_house_thread_ids(view), do: Files.house_thread_ids(view))

  @doc false
  defexport(files_household_path(name), do: Files.household_path(name))

  @doc false
  defexport(files_ids(t), do: Files.ids(t))

  @doc false
  defexport(files_imported?(w), do: Files.imported?(w))

  @doc false
  defexport(files_integer(n), do: Files.integer(n))

  @doc false
  defexport(files_iso(at), do: Files.iso(at))

  @doc false
  defexport(files_last_reply(t), do: Files.last_reply(t))

  @doc false
  defexport(files_load_thread(view, thread), do: Files.load_thread(view, thread))

  @doc false
  defexport(files_locked(w, fun), do: Files.locked(w, fun))

  @doc false
  defexport(files_next_reply(view, thread), do: Files.next_reply(view, thread))

  @doc false
  defexport(files_no_thread(name), do: Files.no_thread(name))

  @doc false
  defexport(files_one_line(v), do: Files.one_line(v))

  @doc false
  defexport(files_optional(key, value), do: Files.optional(key, value))

  @doc false
  defexport(files_posted_doc(view, arg2), do: Files.posted_doc(view, arg2))

  @doc false
  defexport(files_posted_document(path, commit, text),
    do: Files.posted_document(path, commit, text)
  )

  @doc false
  defexport(files_present(view, paths), do: Files.present(view, paths))

  @doc false
  defexport(files_read_view(w), do: Files.read_view(w))

  @doc false
  defexport(files_render(meta, body), do: Files.render(meta, body))

  @doc false
  defexport(files_replies_after(t, doc, n), do: Files.replies_after(t, doc, n))

  @doc false
  defexport(files_reply_path(thread, number, name), do: Files.reply_path(thread, number, name))

  @doc false
  defexport(files_revisions(view), do: Files.revisions(view))

  @doc false
  defexport(files_short(sha), do: Files.short(sha))

  @doc false
  defexport(files_summaries(view, ids, ballots), do: Files.summaries(view, ids, ballots))

  @doc false
  defexport(files_thread_ids(view), do: Files.thread_ids(view))

  @doc false
  defexport(files_thread_kind(meta), do: Files.thread_kind(meta))

  @doc false
  defexport(files_thread_path(name), do: Files.thread_path(name))

  @doc false
  defexport(files_thread_task(meta), do: Files.thread_task(meta))

  @doc false
  defexport(files_thread_text(thread, t, ballot, doc),
    do: Files.thread_text(thread, t, ballot, doc)
  )

  @doc false
  defexport(files_thread_text(thread, t, ballot, doc, reacts),
    do: Files.thread_text(thread, t, ballot, doc, reacts)
  )

  @doc false
  defexport(files_titled(title), do: Files.titled(title))

  @doc false
  defexport(files_trunk_meta(view, thread), do: Files.trunk_meta(view, thread))

  @doc false
  defexport(files_view(w), do: Files.view(w))

  @doc false
  defexport(files_warm(view, paths), do: Files.warm(view, paths))

  @doc false
  defexport(files_warm_threads(view, ids), do: Files.warm_threads(view, ids))

  @doc false
  defexport(files_worded(text, arg2), do: Files.worded(text, arg2))

  @doc false
  defexport(files_work_thread_ids(view), do: Files.work_thread_ids(view))

  @doc false
  defexport(files_writing_turn(meta), do: Files.writing_turn(meta))

  @doc "The house's workspace by its household's id, read from Gaia as the house always was: its members, its name and its audience. A leaf, so any household module may build one without an edge up to the front."
  defexport(house(w), do: Space.house(w))

  @doc "The house's workspace: its household's repository, members, name and audience."
  defexport(house(household_id, members, slug, audience),
    do: Space.house(household_id, members, slug, audience)
  )

  @doc "Delegates to `Workspace.HouseCommitWorker.run/1`."
  defexport(house_commit_worker_run(args), do: HouseCommitWorker.run(args))

  @doc "Delegates to `Workspace.HouseRenderWorker.run/1`."
  defexport(house_render_worker_run(map), do: HouseRenderWorker.run(map))

  @doc "The workspace a house queue's key names (sunna#135): a succession's by its registry id, else the house's by its household's id, which is the key every house queue always had. For the queue's renders and threads, which act for the platform and check no member."
  defexport(keyed(key), do: Space.keyed(key))

  @doc "Whether the actor is one of its members, a witness or a resident."
  defexport(member?(workspace, arg2), do: Space.member?(workspace, arg2))

  @doc "The name the workspace uses for a member actor, or nil when it is not one."
  defexport(member_name(workspace, map), do: Space.member_name(workspace, map))

  @doc "A commit's `seq` in the space, by its full sha or a short one (7 to 40 lower-case hex characters, sima-qian#89): `{:ok, seq}` when exactly one commit the model knows matches, else `:unknown` (none, more than one, or not a sha); the caller then reads Gitea (seshat#164)."
  defexport(model_commit_seq(w, sha), do: Model.commit_seq(w, sha))

  @doc "The threads on a document (seshat#83), `Files.discussed/2`'s rows: `path, title, replies, thread_kind, task`, by path."
  defexport(model_discussed(w, doc_path), do: Model.discussed(w, doc_path))

  @doc "The documents on the shelf, in the shelf's order (the household kinds' order, then path), each `Files.document/2`'s row: `kind, path, title, by, by_id, posted_at, edited_by, edited_by_id, edited_at, source, mode, terms, unpromoted_at`, read off its front matter. No bodies."
  defexport(model_documents(w), do: Model.documents(w))

  @doc "A file's whole text at the head, a post's or any other's; nil when the head has no such file."
  defexport(model_file(w, path), do: Model.file(w, path))

  @doc "Whether a file is other at the head than at the commit numbered `seq`: written by a later commit, or gone. A pinned read of a file so changed reads Gitea for that one file (seshat#164)."
  defexport(model_file_changed_since?(w, path, seq), do: Model.file_changed_since?(w, path, seq))

  @doc "The space's head as the model has it: `{:ok, %{sha, seq}}`, or `{:ok, nil}` when it holds none."
  defexport(model_head(w), do: Model.head(w))

  @doc "Delegates to `Workspace.ModelImportWorker.run/1`."
  defexport(model_import_worker_run(args), do: ModelImportWorker.run(args))

  @doc "A thread's `reacts.md` text (seshat#161): at the head when `at_seq` is nil, else as it stood at that commit (the revision with the greatest `seq` at or before it). Nil when there was none."
  defexport(model_reacts_text(w, thread, at_seq), do: Model.reacts_text(w, thread, at_seq))

  @doc """
  What the house's search reads (seshat#80), as `Search` builds it today: for `scope` `"everything"` or `"threads"` each house thread (its trunk and replies' words, `at` its last reply's instant or its posting), for `"everything"` or `"records"` each document (its words without front matter, `at` its posting), and for `"everything"` or `"charter"` the charter (`CONTRACT.md` and `SHEET.md`, or a succession's `WORKSPACE.md`), whole. `by_ids` is who wrote it. A thread's `reacts.md` is never among them (seshat#161). Unscored and unfiltered: matching stays the caller's.
  """
  defexport(model_search_rows(w, scope), do: Model.search_rows(w, scope))

  @doc "A thread whole, `threads/<id>`: `{:ok, %{trunk: post, replies: [post]}}`, `Files.load_thread/2`'s shape, the replies in path order. `at_seq: n` reads it as it stood at the commit numbered `n` (seshat#164): the posts written at or before it, since a thread only grows. A thread with no trunk (then) is `Files.no_thread/1`'s refusal."
  defexport(model_thread(w, thread), do: Model.thread(w, thread))

  @doc "A thread whole, `threads/<id>`: `{:ok, %{trunk: post, replies: [post]}}`, `Files.load_thread/2`'s shape, the replies in path order. `at_seq: n` reads it as it stood at the commit numbered `n` (seshat#164): the posts written at or before it, since a thread only grows. A thread with no trunk (then) is `Files.no_thread/1`'s refusal."
  defexport(model_thread(w, thread, opts), do: Model.thread(w, thread, opts))

  @doc "The threads as a listing shows them: `which` is `:house` (house threads and house document threads, seshat#128), `:work` (a task's threads and work document threads) or `:all`. Last updated first (seshat#97), then by path. Each is `Files.thread_summary/3`'s map without the ballot (the caller's, from Gaia) and with `posters`, every poster's id."
  defexport(model_threads(w, which), do: Model.threads(w, which))

  @doc "The members' writes in a task's threads and work document threads (seshat#128), `Writes.work_writes/1`'s rows: each trunk and reply with a member and an instant. No bodies."
  defexport(model_work_writes(w), do: Model.work_writes(w))

  @doc "Every member's write on the house's shelf, `Writes.writes/1`'s rows: each house thread's trunk and each reply by a member, each document's posting and its last edit, those with an instant. A task's threads are never among them (seshat#128). No bodies."
  defexport(model_writes(w), do: Model.writes(w))

  @doc "`writes/1` and `work_writes/1` together, `{writes, work_writes}`: the posts of both read at once."
  defexport(model_writes_and_work(w), do: Model.writes_and_work(w))

  @doc "The name of a member by id alone, or nil."
  defexport(name_of(workspace, id), do: Space.name_of(workspace, id))

  @doc "Whether it runs a piece of the house's machinery (`policy`)."
  defexport(runs?(workspace, part), do: Space.runs?(workspace, part))

  @doc "The space it is, as a caller names it: `:house` or `{:succession, id}`."
  defexport(space(workspace), do: Space.space(workspace))

  @doc "The entries of a step's thread, oldest first, read from the thread itself (seshat#125): each `%{seq, number, kind, event, party, to_party, withheld, by, text, at}`, `seq` and `number` its reply's number. A platform line is `event`; an earlier remark, pass or turn its own kind (`withheld` for an old turn whose words were kept out); a reply since is a `remark`, or a `turn` when it was sent to one resident, its event `Replied`. Under no member: [] when the workspace or the thread is not there."
  defexport(step_threads_entries(workspace_id, step), do: StepThreads.entries(workspace_id, step))

  @doc "Opens a step's thread in an open succession's workspace (seshat#125), its trunk the platform's: so the first thing said there has a thread to be said in. `:ok` when it is there already."
  defexport(step_threads_open(workspace_id, step), do: StepThreads.open(workspace_id, step))

  @doc "The steps a succession's workspace holds a thread for (seshat#126)."
  defexport(step_threads_steps(), do: StepThreads.steps())

  @doc "Writes one platform line into a step's thread of a succession's workspace, opening the thread at its first: `entry` is `%{seq, kind, event, by, party, text}` and optionally `to_party`. Answers `:ok`, also when an entry with that `seq` is there already."
  defexport(step_threads_write(workspace_id, step, entry),
    do: StepThreads.write(workspace_id, step, entry)
  )

  @doc "A succession's workspace (seshat#114) from its Gaia registry row (gaia#61): its own repository, its roster as its members, named for her and the episode, its audience the workspace's own. Nil when there is no such workspace or it is no succession's."
  defexport(succession(workspace_id), do: Space.succession(workspace_id))

  @doc "A succession's workspace from its row, roster, her slug and its audience."
  defexport(succession(row, members, her_slug, audience),
    do: Space.succession(row, members, her_slug, audience)
  )
end
