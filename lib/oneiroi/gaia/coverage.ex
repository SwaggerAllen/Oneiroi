defmodule Oneiroi.Gaia.Coverage do
  @moduledoc """
  What a resident of a house on the sign-up sheet has been shown
  (seshat#155), and the change sets her indexes are read against
  (seshat#154), on `coverage-<household id>-<resident id>`: hers, never
  the house's.

  **Delivered coverage** is kept by item, never by time: a thread's
  trunk is item 0 and each reply its number; a shared document is
  covered at the revision (its blob) whose content reached her. It grows
  only from what was delivered into a running wake or turn of hers: an
  item inline in a wake whose manifest was read, or one on a page her
  read returned. A repeat adds nothing.

  **A change set** is the snapshot an index names: the exact items, in
  a fixed order, each pinned at its blob. It lives for its turn, its
  digest or its mention wake; once closed, nothing is read against it
  and nothing grows from it.

  **Her digest** may be opted out of (seshat#157).

  Pure: the items arrive on the commands.
  """

  import Kernel, except: [apply: 2]

  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Error
  alias Oneiroi.Gaia.Events

  @type t :: %__MODULE__{}

  defstruct id: nil,
            household_id: nil,
            resident_id: nil,
            next_set: 1,
            sets: %{},
            threads: %{},
            docs: %{},
            digest_out: false

  @set_kinds ~w(turn digest mention)

  # ---- execute ----

  def execute(%__MODULE__{} = s, %Commands.TakeChangeSet{} = c) do
    if c.kind in @set_kinds and is_list(c.items) do
      [
        %Events.ChangeSetTaken{
          actor: c.actor,
          at: c.at,
          id: c.id,
          household_id: c.household_id,
          resident_id: c.resident_id,
          set_id: "C#{s.next_set}",
          kind: c.kind,
          owner: c.owner,
          items: c.items
        }
      ]
    else
      {:error, Error.new(:gaia_sheet_invalid, :gaia_coverage_set_shape)}
    end
  end

  def execute(%__MODULE__{} = s, %Commands.CloseChangeSet{} = c) do
    case Map.get(s.sets, c.set_id) do
      %{open: true} ->
        [
          %Events.ChangeSetClosed{
            actor: c.actor,
            at: c.at,
            id: c.id,
            set_id: c.set_id,
            reason: c.reason
          }
        ]

      _closed_or_none ->
        []
    end
  end

  # Only items not covered already: a repeated read adds nothing.
  def execute(%__MODULE__{} = s, %Commands.GrowCoverage{} = c) do
    case Map.get(s.sets, c.set_id) do
      %{open: true} ->
        fresh = c.items |> List.wrap() |> Enum.reject(&covered?(s, &1)) |> Enum.uniq()

        if fresh == [],
          do: [],
          else: [
            %Events.CoverageGrown{
              actor: c.actor,
              at: c.at,
              id: c.id,
              set_id: c.set_id,
              items: fresh,
              via: c.via
            }
          ]

      nil ->
        {:error,
         Error.new(:gaia_change_set_unknown, :gaia_coverage_grow_unknown, named: c.set_id)}

      _closed ->
        {:error, Error.new(:gaia_change_set_ended, :gaia_coverage_grow_ended, named: c.set_id)}
    end
  end

  def execute(%__MODULE__{} = s, %Commands.SetDigestOptOut{} = c) do
    if is_boolean(c.out) and c.out != s.digest_out,
      do: [%Events.DigestOptSet{actor: c.actor, at: c.at, id: c.id, out: c.out}],
      else: []
  end

  @doc "Whether an item (as a change set names it) is in her coverage."
  def covered?(s, %{"k" => "doc", "p" => path, "s" => sha}), do: Map.get(s.docs, path) == sha

  def covered?(s, %{"t" => thread, "n" => n}),
    do: MapSet.member?(Map.get(s.threads, thread, MapSet.new()), n)

  def covered?(_s, _item), do: false

  # ---- apply ----

  def apply(%__MODULE__{} = s, %Events.ChangeSetTaken{} = e),
    do: %{
      s
      | id: e.id,
        household_id: e.household_id,
        resident_id: e.resident_id,
        next_set: s.next_set + 1,
        sets:
          Map.put(s.sets, e.set_id, %{
            set_id: e.set_id,
            kind: e.kind,
            owner: e.owner,
            items: e.items,
            taken_at: e.at,
            open: true,
            closed: nil,
            closed_at: nil
          })
    }

  def apply(%__MODULE__{} = s, %Events.ChangeSetClosed{} = e),
    do: %{
      s
      | sets:
          Map.update!(s.sets, e.set_id, &%{&1 | open: false, closed: e.reason, closed_at: e.at})
    }

  def apply(%__MODULE__{} = s, %Events.CoverageGrown{} = e),
    do: Enum.reduce(e.items, s, &cover/2)

  def apply(%__MODULE__{} = s, %Events.DigestOptSet{} = e), do: %{s | id: e.id, digest_out: e.out}

  defp cover(%{"k" => "doc", "p" => path, "s" => sha}, s),
    do: %{s | docs: Map.put(s.docs, path, sha)}

  defp cover(%{"t" => thread, "n" => n}, s),
    do: %{
      s
      | threads: Map.update(s.threads, thread, MapSet.new([n]), &MapSet.put(&1, n))
    }

  defp cover(_other, s), do: s
end
