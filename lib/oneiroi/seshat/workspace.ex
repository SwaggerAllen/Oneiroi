defmodule Oneiroi.Seshat.Workspace do
  @moduledoc """
  A shared workspace as the house's code reads it (seshat#113): plain
  data, never a behaviour, so the library names no system that opens a
  workspace (a Seshat to Janus edge would close a cycle).

  - `kind`: `:household`, or `:succession` (seshat#114), a succession's
    own, its roster Gaia's (gaia#61).
  - `id`: what its lock and its live channel are keyed by; the house's is
    its household's id, a succession's its registry row's.
  - `household_id`: the household it hangs off (its own, for the house).
  - `repo`: its repository's key on the port (`{:household, id}`, or
    `{:workspace, id}`, sima-qian#75).
  - `slug`: its name for citations, nil until named (gaia#44); a
    succession's `<her slug>-<episode>`.
  - `cite_prefix`: what a citation of it starts with (`house/<slug>:`,
    `succession/<her slug>-<episode>:`), nil while it has no name.
  - `audience`: who its words go to, as Kumbukumbu decides a delivery.
  - `members`: its members as Gaia names them (`kind`, `id`, `name`,
    `joined_at`, and for the house what each signed).
  - `policy`: the house machinery it runs (contract, ballots, the sheet,
    gate, check-ins, mentions, watch, rounds, direct turns). The house
    runs every part but direct turns; a succession's runs its rounds and
    direct turns alone (seshat#121).
  - `resident_id`, `episode`, `dry_run`, `state`: a succession's, whose
    it is, which, whether a dry run, and `open`, `archived` or `removed`.
  - `imported`: whether its space answers from the read model's rows
    (seshat#162), as a request's read found it (seshat#166); nil when
    nobody asked, and it is asked again.
  - `governed`: whether that same read found a classification history.
  """

  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.Seshat.Citations,
      Oneiroi.SimaQian
    ],
    exports: [
      Core,
      Files,
      FrontMatter,
      Handlers.HouseRenders,
      Handlers.HouseSpaceRemoval,
      HouseCommitWorker,
      HouseRenderWorker,
      Model,
      ModelImportWorker,
      StepThreads
    ]

  @enforce_keys [:kind, :id, :household_id, :repo]
  defstruct [
    :kind,
    :id,
    :household_id,
    :repo,
    :slug,
    :cite_prefix,
    :audience,
    :resident_id,
    :episode,
    :dry_run,
    :state,
    :imported,
    :governed,
    members: [],
    policy: %{}
  ]

  @type t :: %__MODULE__{}

  @parts [
    :contract,
    :ballots,
    :sheet,
    :gate,
    :checkins,
    :mentions,
    :watch,
    :rounds,
    :direct_turns
  ]
  # A single turn to one resident is a succession's alone (seshat#121; the
  # witness, 2026-12-03: "the drop down for only sending to one resident
  # is a succession only mechanism ... disabling the functionality and not
  # having it available from tools on non-succession threads too").
  @house_policy @parts |> Map.new(&{&1, true}) |> Map.put(:direct_turns, false)
  # A succession's runs the house's rounds and single turns on its step
  # threads (seshat#121, "Adopt the house rules for succession"), and
  # nothing else of the house's (seshat#114): nobody is mentioned,
  # watched or gated in it.
  @succession_policy @parts
                     |> Map.new(&{&1, false})
                     |> Map.merge(%{rounds: true, direct_turns: true})

  @doc """
  The house's workspace by its household's id, read from Gaia as the
  house always was: its members, its name and its audience. A leaf, so
  any household module may build one without an edge up to the front.
  """
  @spec house(String.t() | t()) :: t()
  def house(%__MODULE__{} = w), do: w

  def house(household_id) when is_binary(household_id) do
    {members, slug} = Oneiroi.Gaia.household_roster(household_id)
    house(household_id, members, slug, Oneiroi.Kumbukumbu.audience("household", household_id))
  end

  @doc "The house's workspace: its household's repository, members, name and audience."
  @spec house(String.t(), [map()], String.t() | nil, map()) :: t()
  def house(household_id, members, slug, audience),
    do: %__MODULE__{
      kind: :household,
      id: household_id,
      household_id: household_id,
      repo: {:household, household_id},
      slug: slug,
      cite_prefix: slug && "house/#{slug}:",
      audience: audience,
      members: members,
      policy: @house_policy
    }

  @doc """
  A succession's workspace (seshat#114) from its Gaia registry row
  (gaia#61): its own repository, its roster as its members, named for
  her and the episode, its audience the workspace's own. Nil when there
  is no such workspace or it is no succession's.
  """
  @spec succession(String.t()) :: t() | nil
  def succession(workspace_id) when is_binary(workspace_id) do
    with {:ok, _uuid} <- Ecto.UUID.cast(workspace_id),
         %{kind: "succession"} = row <- Oneiroi.Gaia.workspace(workspace_id) do
      slug =
        case Oneiroi.AgathosDaimon.fetch(row.resident_id) do
          {:ok, r} -> r.slug
          _gone -> nil
        end

      succession(
        row,
        Oneiroi.Gaia.workspace_members(workspace_id),
        slug,
        Oneiroi.Kumbukumbu.audience("workspace", workspace_id)
      )
    else
      _none -> nil
    end
  end

  @doc "A succession's workspace from its row, roster, her slug and its audience."
  @spec succession(map(), [map()], String.t() | nil, map()) :: t()
  def succession(row, members, her_slug, audience) do
    slug = her_slug && "#{her_slug}-#{row.episode}"

    %__MODULE__{
      kind: :succession,
      id: row.id,
      household_id: row.household_id,
      repo: {:workspace, row.id},
      slug: slug,
      cite_prefix: slug && "succession/#{slug}:",
      audience: audience,
      members: members,
      policy: @succession_policy,
      resident_id: row.resident_id,
      episode: row.episode,
      dry_run: row.dry_run,
      state: row.state
    }
  end

  @doc """
  The workspace a house queue's key names (sunna#135): a succession's by
  its registry id, else the house's by its household's id, which is the
  key every house queue always had. For the queue's renders and threads,
  which act for the platform and check no member.
  """
  @spec keyed(String.t()) :: t()
  def keyed(key) when is_binary(key), do: succession(key) || house(key)

  @doc "The space it is, as a caller names it: `:house` or `{:succession, id}`."
  @spec space(t()) :: :house | {:succession, String.t()}
  def space(%__MODULE__{kind: :household}), do: :house
  def space(%__MODULE__{kind: :succession, id: id}), do: {:succession, id}

  @doc "Whether the actor is one of its members, a witness or a resident."
  def member?(%__MODULE__{members: members}, %{kind: kind, id: id})
      when kind in [:witness, :resident] do
    k = Atom.to_string(kind)
    Enum.any?(members, &(&1.kind == k and &1.id == id))
  end

  def member?(%__MODULE__{}, _actor), do: false

  @doc "The name the workspace uses for a member actor, or nil when it is not one."
  def member_name(%__MODULE__{members: members}, %{kind: kind, id: id}) do
    k = Atom.to_string(kind)
    Enum.find_value(members, fn m -> if m.kind == k and m.id == id, do: m.name end)
  end

  @doc "The name of a member by id alone, or nil."
  def name_of(%__MODULE__{}, nil), do: nil

  def name_of(%__MODULE__{members: members}, id),
    do: Enum.find_value(members, &(&1.id == id && &1.name))

  @doc "Whether it runs a piece of the house's machinery (`policy`)."
  def runs?(%__MODULE__{policy: policy}, part), do: Map.get(policy, part, false)
end
