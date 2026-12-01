defmodule Oneiroi.Seshat.Workspace do
  @moduledoc """
  A shared workspace as the house's code reads it (seshat#113): plain
  data, never a behaviour, so the library names no system that opens a
  workspace (a Seshat to Janus edge would close a cycle).

  - `kind`: `:household` today; a succession's is slice 4's.
  - `id`: what its lock and its live channel are keyed by; the house's is
    its household's id.
  - `household_id`: the household it hangs off (its own, for the house).
  - `repo`: its repository's key on the port (`{:household, id}`).
  - `slug`: its name for citations, nil until named (gaia#44).
  - `cite_prefix`: what a citation of it starts with (`house/<slug>:`),
    nil while it has no name.
  - `audience`: who its words go to, as Kumbukumbu decides a delivery.
  - `members`: its members as Gaia names them (`kind`, `id`, `name`,
    `joined_at`, and for the house what each signed).
  - `policy`: the house machinery it runs (contract, ballots, beats,
    gate, check-ins), each `true` for the house.
  """

  @enforce_keys [:kind, :id, :household_id, :repo]
  defstruct [
    :kind,
    :id,
    :household_id,
    :repo,
    :slug,
    :cite_prefix,
    :audience,
    members: [],
    policy: %{}
  ]

  @type t :: %__MODULE__{}

  @house_policy %{contract: true, ballots: true, beats: true, gate: true, checkins: true}

  @doc """
  The house's workspace by its household's id, read from Gaia as the
  house always was: its members, its name and its audience. A leaf, so
  any household module may build one without an edge up to the front.
  """
  @spec house(String.t() | t()) :: t()
  def house(%__MODULE__{} = w), do: w

  def house(household_id) when is_binary(household_id),
    do:
      house(
        household_id,
        Oneiroi.Gaia.household_members(household_id),
        Oneiroi.Gaia.household_slug(household_id),
        Oneiroi.Kumbukumbu.audience("household", household_id)
      )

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

  @doc "Whether it runs a piece of the house's machinery (`policy`)."
  def runs?(%__MODULE__{policy: policy}, part), do: Map.get(policy, part, false)
end
