defmodule Oneiroi.Seshat.Household.Reading do
  @moduledoc """
  One path read (seshat#61, #64): a thread, a document, `CONTRACT.md`
  or `BEATS.md`, by path or by citation, and what a witness may see.

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Config
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.Core
  alias Oneiroi.Seshat.Household.Edits
  alias Oneiroi.Seshat.Household.Files
  alias Oneiroi.Seshat.HouseWorking
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.SimaQian.Repos

  @contract "CONTRACT.md"
  @workspace "WORKSPACE.md"
  @beats "BEATS.md"
  @cutover "records/work-queue-at-cutover.md"

  @doc false
  # `space:` names the workspace (seshat#114): the house, the default, or
  # `{:succession, id}`.
  def read(%Actor{} = actor, name, opts \\ []) do
    with {:ok, w} <- Core.workspace(actor, Keyword.get(opts, :space, :house)),
         {:ok, now} <- Core.provision(w),
         {:ok, head} <- Repos.head(now.repo),
         {:ok, view, commit} <- pinned(now, Keyword.get(opts, :at), head),
         {:ok, doc} <- read_in(actor, w, view, name),
         {:ok, doc} <- after_point(now, doc, Keyword.get(opts, :since)) do
      # Reading a thread in a house wake is answering it (seshat#90).
      if w.kind == :household and actor.kind == :resident and is_binary(name) and
           Files.thread_path(name),
         do: HouseWorking.reading(w.id, actor.id, Files.thread_path(name))

      {:ok,
       doc
       |> Map.put(:commit, commit)
       |> Map.put(:cited_as, cited_as(w, doc, commit))
       |> Map.put(:since, since(actor, w, now, doc, commit, head))}
    end
  end

  @doc false
  def read_cited(actor, cite, opts \\ [])

  # A succession's citation (seshat#116): found on the reader's own roster
  # rows alone, so a reader not on its roster is refused as one, and none
  # is read once its workspace was removed.
  def read_cited(%Actor{} = actor, %{succession: name, path: path, at: at}, opts) do
    with {:ok, space} <- cited_succession(actor, name),
         do: read(actor, path, opts |> Keyword.put(:at, at) |> Keyword.put(:space, space))
  end

  def read_cited(%Actor{} = actor, %{house: house, path: path, at: at}, opts) do
    with {:ok, %Workspace{id: mine}} <- Core.workspace(actor) do
      case Gaia.household_by_slug(house) do
        ^mine ->
          read(actor, path, Keyword.put(opts, :at, at))

        nil ->
          {:error,
           Error.new(:seshat_household_no_such_document, :seshat_household_cited_house_unknown,
             house: house
           )}

        _another ->
          {:error,
           Error.new(:seshat_household_not_member, :seshat_household_cited_house_not_mine,
             house: house
           )}
      end
    end
  end

  defp cited_succession(actor, name) do
    found =
      Enum.find(Gaia.workspaces_of(actor), fn w ->
        w.kind == "succession" and succession_name(w) == name
      end)

    case found do
      %{state: "removed"} ->
        {:error, Error.new(:seshat_workspace_removed, :seshat_workspace_cited_removed)}

      %{id: id} ->
        {:ok, {:succession, id}}

      nil ->
        {:error,
         Error.new(:seshat_workspace_not_member, :seshat_workspace_cited_not_member,
           succession: name
         )}
    end
  end

  defp succession_name(w) do
    case AgathosDaimon.fetch(w.resident_id) do
      {:ok, r} -> "#{r.slug}-#{w.episode}"
      _gone -> nil
    end
  end

  # A thread's replies after a point (seshat#112): a reply number, or a
  # commit, whose last reply then is the point; `new` on the thread read.
  # A thread absent at that commit had no replies then. Anything but a
  # thread is read as it is, and the caller says since is a thread's.
  defp after_point(_now, doc, nil), do: {:ok, doc}

  defp after_point(_now, %{kind: "thread"} = doc, {:reply, n}),
    do: {:ok, Map.put(doc, :new, Files.replies_after(doc, doc.doc, n))}

  defp after_point(now, %{kind: "thread"} = doc, {:commit, at}) do
    with {:ok, files} <- Repos.snapshot_at(now.repo, at) do
      n =
        case Files.load_thread(%{now | files: files}, doc.path) do
          {:ok, then} -> Files.last_reply(then)
          _absent -> 0
        end

      {:ok, Map.put(doc, :new, Map.put(Files.replies_after(doc, doc.doc, n), :commit, at))}
    end
  end

  defp after_point(_now, doc, _since), do: {:ok, doc}

  # A succession's has WORKSPACE.md in the house's charter's place
  # (seshat#114), and no contract, beats or cutover.
  defp read_in(actor, %Workspace{kind: :succession} = w, view, name) do
    cond do
      name in [@workspace, "workspace"] -> read_workspace(view)
      thread = Files.thread_path(name) -> read_thread(actor, w, view, thread)
      true -> read_document(actor, w, view, name)
    end
  end

  defp read_in(actor, w, view, name) do
    cond do
      name in [@contract, "contract"] -> read_contract(view)
      name in [@beats, "beats"] -> read_beats(view)
      name == @cutover -> read_cutover(view)
      thread = Files.thread_path(name) -> read_thread(actor, w, view, thread)
      true -> read_document(actor, w, view, name)
    end
  end

  defp read_workspace(view),
    do:
      {:ok,
       %{
         path: @workspace,
         kind: "workspace",
         title: "The succession's workspace",
         content: Files.file(view, @workspace) || ""
       }}

  # The house as it stood at a commit a citation pinned (sima-qian#61),
  # or as it stands now.
  defp pinned(now, nil, head), do: {:ok, now, head}

  defp pinned(now, at, _head) do
    with {:ok, files} <- Repos.snapshot_at(now.repo, at), do: {:ok, %{now | files: files}, at}
  end

  @doc false
  # The workspace's citation prefix (seshat#113), the house's
  # `house/<slug>:`, nil while it is unnamed.
  def cited_as(workspace, doc, commit) do
    with prefix when is_binary(prefix) <- Workspace.house(workspace).cite_prefix,
         sha when is_binary(sha) <- commit do
      ref =
        case doc.kind do
          "thread" -> "thread/" <> String.replace_prefix(doc.path, "threads/", "")
          _document -> "doc/" <> doc.path
        end

      "#{prefix}#{ref}@#{String.slice(sha, 0, 12)}"
    else
      _unnamed -> nil
    end
  end

  # What changed since the pin, said plainly (sima-qian#61): a thread
  # only grows (its replies are create-only), so how many replies came
  # since; a document, whether its words are still the ones cited. Nil
  # when read as it stands.
  defp since(_actor, _w, _now, _doc, _commit, nil), do: nil

  defp since(actor, w, now, doc, commit, head) do
    cond do
      String.starts_with?(head, commit) -> nil
      doc.kind == "thread" -> thread_since(actor, w, now, doc)
      true -> document_since(now, doc)
    end
  end

  defp thread_since(actor, w, now, doc) do
    case read_thread(actor, w, now, doc.path) do
      {:ok, current} -> replies_since(length(current.replies) - length(doc.replies))
      _gone -> "the thread is no longer on the shelf"
    end
  end

  defp replies_since(n) when n <= 0, do: nil

  defp replies_since(1), do: "1 reply since it was cited"

  defp replies_since(n), do: "#{n} replies since it was cited"

  defp document_since(now, doc) do
    cond do
      not Files.has?(now, doc.path) -> "the document is no longer on the shelf"
      Files.file(now, doc.path) == doc.content -> nil
      true -> "changed since it was cited; read it without the commit for its words now"
    end
  end

  # The contract's rendering, at the root of a directory the household's
  # id named; no request value reaches the path.
  defp read_contract(view),
    do:
      {:ok,
       %{
         path: @contract,
         kind: "contract",
         title: "The household contract",
         content: Files.file(view, @contract) || ""
       }}

  # The beats' record (seshat#71), at the root as the contract is; before
  # the first beat event it is not there yet.
  # The old queues' record at the cutover (sunna#84), the platform's
  # rendering at a path the household's id named.
  defp read_cutover(view) do
    case Files.file(view, @cutover) do
      text when is_binary(text) ->
        {:ok, %{path: @cutover, kind: "house", title: "The work queue at cutover", content: text}}

      _absent ->
        {:error,
         Error.new(:seshat_household_no_such_document, :seshat_household_cutover_absent,
           path: @cutover
         )}
    end
  end

  defp read_beats(view) do
    case Files.file(view, @beats) do
      text when is_binary(text) ->
        {:ok, %{path: @beats, kind: "beats", title: "The household's beats", content: text}}

      {:error, _} ->
        {:error,
         Error.new(:seshat_household_no_such_document, :seshat_household_beats_absent,
           path: @beats
         )}
    end
  end

  defp read_thread(actor, w, view, thread) do
    with {:ok, t} <- Files.load_thread(view, thread),
         true <- visible?(actor, w, Files.ids(t)) || :hidden do
      ballot =
        if Workspace.runs?(w, :ballots), do: Gaia.household_ballot_for_thread(w.id, thread)

      doc = Files.posted_doc(view, t)

      {:ok,
       %{
         path: thread,
         kind: "thread",
         title: t.trunk.meta["title"],
         # Its kind and task (seshat#128, #129), fixed at its opening.
         thread_kind: Files.thread_kind(t),
         task: Files.thread_task(t),
         trunk: t.trunk,
         replies: Enum.map(t.replies, &entry/1),
         ballot: ballot,
         doc: doc,
         content: Files.thread_text(thread, t, ballot, doc)
       }}
    else
      :hidden -> Files.no_thread(thread)
      other -> other
    end
  end

  # A reply as Work and the house read it: who wrote it, by kind, and for
  # a link line (seshat#130) the post it jumps to.
  defp entry(%{meta: meta} = r) do
    kind =
      if meta["by_kind"] in ~w(resident witness platform link),
        do: meta["by_kind"],
        else: "platform"

    r = Map.put(r, :by_kind, kind)

    if kind == "link",
      do:
        Map.put(r, :link, %{
          thread: meta["link_thread"],
          reply: Files.integer(int(meta["link_reply"])) || 0,
          doc: meta["doc"],
          author: meta["link_author"],
          first_words: r.body |> String.split(": ", parts: 2) |> List.last() |> String.trim()
        }),
      else: r
  end

  defp int(v) do
    case Integer.parse(to_string(v || "")) do
      {n, ""} -> n
      _other -> nil
    end
  end

  defp read_document(actor, w, view, name) do
    with {:ok, path} <- Files.household_path(name),
         text when is_binary(text) <- Files.file(view, path) || :absent,
         {meta, _body} = Files.frontmatter(text),
         true <- visible?(actor, w, [meta["by_id"]]) || :absent do
      share = Edits.sharing_of(meta)

      {:ok,
       %{
         path: path,
         kind: Kinds.kind_of(path).kind,
         title: meta["title"] || path,
         content: text,
         sharing: Map.put(share, :owner, owner_name(w, share.owner_id)),
         discussed: Files.discussed(view, path)
       }}
    else
      {:error, %Error{}} = refused ->
        refused

      _absent ->
        {:error,
         Error.new(:seshat_household_no_such_document, :seshat_household_read_absent, path: name)}
    end
  end

  defp owner_name(%Workspace{kind: :household, id: id}, owner_id),
    do: Edits.owner_name(id, owner_id)

  defp owner_name(w, owner_id), do: Workspace.name_of(w, owner_id)

  @doc false
  def readable?(%Actor{} = actor, repo, path) do
    case workspace_of(actor, repo) do
      {:ok, w} -> readable_in?(actor, w, path)
      _none -> false
    end
  end

  defp workspace_of(actor, {:household, _id} = repo) do
    with {:ok, %Workspace{repo: ^repo} = w} <- Core.workspace(actor), do: {:ok, w}
  end

  defp workspace_of(actor, repo) do
    Enum.find_value(Gaia.workspaces_of(actor), :none, fn
      %{kind: "succession", state: state, id: id} when state != "removed" ->
        case Core.workspace(actor, {:succession, id}) do
          {:ok, %Workspace{repo: ^repo} = w} -> {:ok, w}
          _other -> nil
        end

      _other ->
        nil
    end)
  end

  # Only a witness reading `own` is ever narrowed; the file's ids are
  # read from the house as it stands.
  defp readable_in?(%Actor{kind: :witness} = actor, %Workspace{kind: :household} = w, path) do
    case Config.fetch!(:seshat, :household_witness_reads) do
      :whole -> true
      :own -> took_part?(actor, w, path)
    end
  end

  defp readable_in?(_actor, _w, _path), do: true

  defp took_part?(actor, w, path) do
    with {:ok, now} <- Core.provision(w),
         ids when is_list(ids) <- authors(now, path, Files.thread_path(path)) do
      visible?(actor, w, ids)
    else
      _unread -> false
    end
  end

  # Who wrote a house document (its frontmatter's author), or every
  # poster of a thread; none when it cannot be read.
  defp authors(now, path, nil) do
    case Files.file(now, path) do
      text when is_binary(text) -> [elem(Files.frontmatter(text), 0)["by_id"]]
      _absent -> :absent
    end
  end

  defp authors(now, _path, thread) do
    case Files.load_thread(now, thread) do
      {:ok, t} -> Files.ids(t)
      _absent -> :absent
    end
  end

  @doc false
  # What a witness reads (seshat#64, the resident's lean on design
  # household-communication §8, his word awaited): `whole` (the default),
  # every witness every room; `own`, a witness only what it or a resident
  # it witnesses took part in. A resident always reads whole. The
  # witness reads a succession's workspace whole (seshat#114).
  def visible?(%Actor{}, %Workspace{kind: :succession}, _ids), do: true

  def visible?(actor, %Workspace{id: id}, ids), do: visible?(actor, id, ids)

  def visible?(%Actor{kind: :witness, id: id}, _household_id, ids) do
    case Config.fetch!(:seshat, :household_witness_reads) do
      :whole -> true
      :own -> Enum.any?(ids, &(&1 in [id | Gaia.witnessed_residents(id)]))
    end
  end

  def visible?(%Actor{}, _household_id, _ids), do: true
end
