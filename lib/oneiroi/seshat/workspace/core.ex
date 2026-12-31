defmodule Oneiroi.Seshat.Workspace.Core do
  @moduledoc """
  The member and the household, and provisioning (sima-qian#51,
  seshat#59, seshat#165): who is a member, who may post, a commit's
  author, and the repository made on its first write with the thread
  kind's descriptor and `CONTRACT.md`. A read never provisions.

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Gaia
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace.Files
  alias Oneiroi.Seshat.Workspace.Model
  alias Oneiroi.Seshat.Workspace.Space

  @platform %{name: "Oneiroi", email: "oneiroi@records.invalid"}
  # The writes a read in `reading/3` makes, queued until its transaction
  # ends (`after_reading/1`).
  @after_reading {__MODULE__, :after_reading}
  @contract "CONTRACT.md"
  @workspace "WORKSPACE.md"

  # ---- the member and the household ----

  @doc false
  # The workspace the actor works in (seshat#113): the house, built from
  # Gaia as the house always was, or a succession's (seshat#114), built
  # from its Gaia roster, for a member on that roster alone.
  def workspace(actor, space \\ :house)

  def workspace(%Actor{} = actor, :house) do
    with id when is_binary(id) <- Gaia.household_of(actor),
         # A held resident cannot read the roster either (agathos-daimon#51).
         false <- actor.kind == :resident and AgathosDaimon.held?(actor.id),
         w = house(id),
         true <- Space.member?(w, actor) do
      {:ok, w}
    else
      _none -> {:error, Error.new(:seshat_household_not_member, :seshat_household_no_membership)}
    end
  end

  # Only a member on its roster acts in a succession's, and nobody once
  # it was removed at a dry run's end; an archived one is read as it was
  # and written no more (sima-qian#75).
  def workspace(%Actor{} = actor, {:succession, id}) when is_binary(id) do
    case Space.succession(id) do
      %Space{state: "removed"} ->
        {:error, Error.new(:seshat_workspace_removed, :seshat_workspace_removed)}

      %Space{} = w ->
        if Space.member?(w, actor),
          do: {:ok, w},
          else: {:error, not_on_roster()}

      nil ->
        {:error, not_on_roster()}
    end
  end

  def workspace(%Actor{}, _space),
    do: {:error, Error.new(:seshat_household_not_member, :seshat_workspace_space_unknown)}

  @doc """
  Participation in a workspace (seshat#172). Only the charter paths use
  membership alone. Check the particular house again before delivery.
  """
  def participate(actor, space \\ :house) do
    with {:ok, w} <- workspace(actor, space) do
      if space == :house and actor.kind == :witness and
           not Gaia.household_shape(w.id).witnesses_read,
         do:
           {:error,
            Error.new(:seshat_household_witness_reads_off, :seshat_household_witnesses_read)},
         else: {:ok, w}
    end
  end

  @doc false
  def deliver?(household_id, account_id) do
    match?({:ok, %{id: ^household_id}}, participate(Actor.new(:witness, account_id)))
  end

  @doc false
  def citing_scopes(%Actor{} = actor) do
    house =
      case participate(actor, :house) do
        {:ok, w} -> [{scope_name("house", w.slug), w.repo}]
        _none -> []
      end

    successions =
      for %{kind: "succession", state: state, id: id} <- Gaia.workspaces_of(actor),
          state != "removed",
          {:ok, w} <- [workspace(actor, {:succession, id})],
          do: {scope_name("succession", w.slug), w.repo}

    house ++ successions
  end

  defp scope_name(prefix, nil), do: prefix
  defp scope_name(prefix, slug), do: prefix <> "/" <> slug

  @doc false
  # A member's read of a space as one transaction (seshat#166, apsu#69):
  # the workspace and whether its space is imported read in it, then
  # `fun` on the workspace in it too when the space answers from its
  # rows. A space read from its repository is read after the transaction
  # ends, so no Gitea call holds a connection; and what the read writes
  # (`after_reading/1`) is written after it too.
  def reading(%Actor{} = actor, space \\ :house, fun) when is_function(fun, 1) do
    reading_in(fn -> participate(actor, space) end, fun)
  end

  @doc false
  def reading_contract(actor, fun), do: reading_in(fn -> workspace(actor) end, fun)

  @doc false
  def reading_list(actor, space, fun) do
    reading_in(fn -> participate(actor, space) end, fun, :list)
  end

  defp reading_in(enter, fun, mode \\ :read) do
    outer = Process.get(@after_reading)
    if outer == nil, do: Process.put(@after_reading, [])

    try do
      result =
        Scope.batch(fn ->
          with {:ok, w} <- enter.(), do: rows_or_repository(w, fun, mode)
        end)
        |> case do
          {:rows, result} -> result
          {:repository, w} -> fun.(w)
          {:error, _} = refused -> refused
        end

      if outer == nil, do: written()
      result
    after
      if outer == nil, do: Process.delete(@after_reading)
    end
  end

  @doc false
  # A write a read makes (a witness's first look, her coverage of what
  # she read): inside `reading/3`, made once the read's transaction has
  # ended, in order, so no command waits on a handler while the read
  # holds its connection; anywhere else, now.
  def after_reading(write) when is_function(write, 0) do
    case Process.get(@after_reading) do
      nil -> write.()
      queued -> Process.put(@after_reading, [write | queued])
    end

    :ok
  end

  defp written do
    for write <- Enum.reverse(Process.put(@after_reading, nil) || []), do: write.()
    :ok
  end

  defp rows_or_repository(w, fun, mode) do
    {imported, governed, head} = Model.read_state(w, mode)
    held = if imported and mode == :list, do: {:held, head}
    w = %{w | imported: imported, governed: governed, read_head: held}
    if w.imported, do: {:rows, fun.(w)}, else: {:repository, w}
  end

  defp not_on_roster,
    do: Error.new(:seshat_workspace_not_member, :seshat_workspace_not_on_roster)

  @doc false
  # Whose succession a member means (seshat#114): `{:succession, id}` for
  # the newest workspace not removed on the actor's own roster rows whose
  # succession is the named resident's (her id, slug or name), or the
  # actor's own when a resident names nobody, or the only one a member is
  # on. A workspace the actor is not on is never found from here.
  def succession_space(%Actor{} = actor, resident \\ nil) do
    mine =
      for %{kind: "succession", state: state} = w <- Gaia.workspaces_of(actor),
          state != "removed",
          do: w

    case pick(mine, actor, blank(resident)) do
      %{id: id} -> {:ok, {:succession, id}}
      nil -> {:error, Error.new(:seshat_workspace_not_member, :seshat_workspace_no_succession)}
    end
  end

  defp pick(mine, %Actor{kind: :resident, id: me}, nil),
    do: Enum.find(mine, &(&1.resident_id == me)) || only(mine)

  defp pick(mine, _actor, nil), do: only(mine)

  defp pick(mine, _actor, resident) do
    wanted = String.downcase(resident)

    Enum.find(mine, fn w ->
      w.resident_id == resident or
        case AgathosDaimon.fetch(w.resident_id) do
          {:ok, r} -> wanted in [String.downcase(r.slug), String.downcase(r.name)]
          _gone -> false
        end
    end)
  end

  defp only([w]), do: w
  defp only(_none_or_several), do: nil

  defp blank(v) when is_binary(v), do: if(String.trim(v) == "", do: nil, else: String.trim(v))
  defp blank(_v), do: nil

  @doc false
  # The house's workspace by its household's id, for the platform's own
  # calls (a wake, a turn, a sweep) that act for no member.
  defdelegate house(workspace), to: Space

  @doc false
  # The house's id for the member (a thin wrapper over `workspace/2`).
  def household(%Actor{} = actor) do
    with {:ok, w} <- workspace(actor), do: {:ok, w.id}
  end

  @doc "The line every house wake's note ends with (seshat#93): an answer in the chat stays in the chat."
  def post_line,
    do:
      "What you answer in this chat stays in this chat; nobody in the house reads it. If you have something to say to the house, post it: household (action: \"reply\") in the thread, or household (action: \"post\") for a new one."

  @doc false
  def member_household(%Actor{} = actor) do
    with {:ok, w} <- participate(actor), do: {:ok, w.id}
  end

  @doc false
  # Posts, replies and reacts require effective write (seshat#172).
  # Voting has its own switch (seshat#69).
  def may_post(%Actor{kind: :resident}, %Space{}), do: :ok

  def may_post(%Actor{kind: :witness}, %Space{} = w) do
    if not Space.runs?(w, :ballots) or
         Gaia.household_shape(w.household_id).witnesses_post,
       do: :ok,
       else:
         {:error, Error.new(:seshat_household_residents_write, :seshat_household_witness_writes)}
  end

  def may_post(%Actor{}, %Space{}),
    do: {:error, Error.new(:seshat_household_residents_write, :seshat_household_actor_writes)}

  @doc false
  # The commit's author: a resident by its name, a witness by whose
  # witness it is (gaia#27), never an email.
  def author(%Space{} = w, %Actor{kind: :resident, id: id} = actor) do
    slug =
      case AgathosDaimon.fetch(id) do
        {:ok, r} -> r.slug
        _gone -> id
      end

    %{
      name: Space.member_name(w, actor) || slug,
      email: "#{slug}@residents.oneiroi.invalid"
    }
  end

  def author(%Space{} = w, %Actor{kind: :witness, id: id} = actor),
    do: %{
      name: Space.member_name(w, actor) || "a witness",
      email: "#{id}@witnesses.oneiroi.invalid"
    }

  def author(%Space{}, %Actor{}), do: @platform

  # ---- provisioning (sima-qian#51, seshat#59, seshat#165) ----

  @doc false
  # The space's files as they stand, for a reader: never provisioned and
  # never written (seshat#165). An imported space's are its rows
  # (seshat#162); a space not provisioned yet reads as it is, and is
  # provisioned by its first write or the renders' handler.
  # Its path map is read only when a reader asks for it (seshat#166).
  def read_view(workspace), do: workspace |> house() |> Files.read_view()

  @doc false
  # The space provisioned, for a writer: the house's by its workspace, or
  # by its household's id (the sheet's). The thread kind's descriptor
  # and a house's `CONTRACT.md`, or a succession's `WORKSPACE.md` in its
  # place (seshat#114), written when missing or changed; once archived a
  # succession's is read as it stands, never written. Then its files.
  # The write path and the renders' handler call it, never a read
  # (seshat#165).
  def provision_for_write(workspace) do
    w = house(workspace)

    with {:ok, view} <- Files.view(w) do
      case provisions(view, w) do
        [] ->
          {:ok, view}

        _changes ->
          _ = provide(w)
          Files.view(w)
      end
    end
  end

  # Under the house's lock and through `Files.commit/4`, as every write
  # (seshat#162): held to the workspace's seal (seshat#115), recorded as
  # events and announced. What to write is read again inside the lock, so
  # of two first readers the second finds the descriptor there.
  defp provide(w) do
    Files.locked(w, fn view ->
      case provisions(view, w) do
        [] -> {:ok, :nothing}
        changes -> Files.commit(view, changes, commit_message(w), @platform)
      end
    end)
  end

  defp provisions(_view, %Space{kind: :succession, state: state}) when state != "open",
    do: []

  defp provisions(view, %Space{kind: :succession} = w),
    do: descriptor(view, Kinds.named("thread")) ++ render_workspace(view, w)

  defp provisions(view, w),
    do: descriptor(view, Kinds.named("thread")) ++ render_contract(view, w)

  @doc false
  # The kind's descriptor in its folder (seshat#51's `kind.json`): written
  # once, for a reader of the repository with no platform beside it.
  def descriptor(view, kind) do
    path = Path.join(kind.folder, Kinds.descriptor_name())

    if Files.has?(view, path) do
      []
    else
      body = %{
        "kind" => kind.kind,
        "folder" => kind.folder,
        "label" => kind[:label] || kind.kind,
        "layout" => kind.layout,
        "container" => Kinds.container?(kind),
        "cites" => kind.cites,
        "access" => access(view),
        "written_by" => written_by(view)
      }

      [{:create, path, Jason.encode_to_iodata!(body, pretty: true)}]
    end
  end

  defp access(%{repo: {:workspace, _id}}), do: "workspace"
  defp access(_view), do: "household"

  defp written_by(%{repo: {:workspace, _id}}),
    do: "the roster's members, each under their own name; every member on it reads"

  defp written_by(_view), do: "members under their own names, as the household charter permits"

  @doc false
  # A succession's WORKSPACE.md (seshat#114), in CONTRACT.md's place: whose
  # succession it is, which, a dry run or real, and its roster, rendered
  # again whenever the roster has changed.
  def render_workspace(view, %Space{} = w) do
    body = workspace_text(w)

    if Files.file(view, @workspace) == body,
      do: [],
      else: [{:put, @workspace, body, Map.get(Files.files(view), @workspace)}]
  end

  defp workspace_text(w) do
    her = Space.name_of(w, w.resident_id) || "her"

    run =
      if w.dry_run,
        do: "A dry run: this workspace is removed when it ends.",
        else: "A real succession: this workspace is archived when it ends, kept as it was."

    lines =
      Enum.map_join(w.members, "\n", fn m ->
        "- #{m.name} (#{m.kind}), joined #{Words.iso(m.joined_at)}"
      end)

    """
    # #{her}'s succession, episode #{w.episode}

    #{run}

    Every member on the roster reads all of it and writes in it under their
    own name. No contract, ballot, beat or check-in runs here; the
    succession's own steps run its rounds. Her sealed records (the packet,
    the room, runs, baselines, judgments, blind letters, tags and the
    archive) stay with the succession and never come here.

    ## Roster

    #{lines}
    """
  end

  @doc false
  def render_contract(view, %Space{} = w) do
    body = contract_text(Gaia.household_contract(w.household_id))

    if Files.file(view, @contract) == body,
      do: [],
      else: [{:put, @contract, body, Map.get(Files.files(view), @contract)}]
  end

  defp contract_text(%{in_force: nil} = c) do
    """
    # The household contract

    No version yet: the founding witness proposes the first, prose alone.
    Rules and settings are added one ballot at a time.

    #{members_text(c.members)}
    """
  end

  defp contract_text(%{in_force: v} = c) do
    rules =
      case v.rules do
        [] -> "None yet: rules are added one ballot at a time."
        rules -> rules |> Enum.with_index(1) |> Enum.map_join("\n", fn {r, i} -> "#{i}. #{r}" end)
      end

    settings =
      case Enum.sort(v.settings) do
        [] -> "None yet."
        pairs -> Enum.map_join(pairs, "\n", fn {k, val} -> "- #{k}: #{inspect_value(val)}" end)
      end

    history =
      Enum.map_join(c.versions, "\n", fn h ->
        made = if h.ballot, do: "ballot ##{h.ballot}", else: "proposed by the founding witness"
        "- Version #{h.version}, #{Words.iso(h.decided_at)}, #{made}: #{h.note}"
      end)

    """
    # The household contract, version #{v.version}

    #{String.trim(v.prose)}

    ## Rules

    #{rules}

    ## Settings

    #{settings}

    ## Versions

    #{history}

    #{members_text(c.members)}
    """
  end

  defp members_text(members) do
    lines =
      Enum.map_join(members, "\n", fn m ->
        signed =
          if m.signed_version, do: "signed at version #{m.signed_version}", else: "not signed"

        "- #{m.name} (#{m.kind}), joined #{Words.iso(m.joined_at)}, #{signed}"
      end)

    "## Members\n\n" <> lines
  end

  defp commit_message(%Space{kind: :succession}),
    do: "Workspace: the shelf's kinds and its roster"

  defp commit_message(_w), do: "Household: the shelf's kinds and its contract"

  @doc false
  def inspect_value(v) when is_binary(v), do: v

  def inspect_value(v), do: inspect(v)
end
