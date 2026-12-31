defmodule Oneiroi.Seshat.Household.PromotionChecks do
  @moduledoc """
  The checks a promotion of her file makes before it writes, in a form
  that takes no turn and writes nothing (seshat/household#8): her
  promotion's tool calls them before it acts, and the household reach
  read calls the same functions, so the read can never drift from the
  act.

  - `file/4`: the file's words at a commit against the audience
    (kumbukumbu#83, kumbukumbu#85), decided by the turn that wrote them.
  - `widening/4`: for a record- or code-sourced copy, each source as it
    stands now (kumbukumbu#215).
  - who may publish the path and which draft (seshat/library#20) is
    `Library.published_check/4`, which the publish itself runs.
  - who may promote into the house is `Workspace.participate/2` and
    `Workspace.may_post/2`, which the promotion runs.

  Each answers what fired as data, never in words: the promotion's tool
  says it to her; the reach read says only `held`.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat.Citations
  alias Oneiroi.Seshat.Provenance

  @typedoc "Why a widening would be refused, for the caller to say or to keep."
  @type refusal ::
          :unplaced
          | :no_audience
          | {:labels, map(), [map()]}
          | {:unreadable, map()}
          | {:changed, map()}

  @doc """
  Whether her file at `path` and `commit` (nil: the head) may reach
  `audience` (kumbukumbu#83): `:ok`; `{:withheld, error}`, the domain
  check's refusal; or `:no_file`, there being no such file to decide
  (a promotion's tool leaves that refusal to the promotion; the reach
  read counts it `held`).
  """
  @spec file(String.t(), String.t(), String.t() | nil, map()) ::
          :ok | :no_file | {:withheld, term()}
  def file(resident_id, path, commit, audience) do
    case Provenance.of(resident_id, path, commit) do
      {:ok, file} ->
        case Kumbukumbu.delivery_check_file(resident_id, %{}, audience, file) do
          {:ok, _decision} -> :ok
          {:error, error} -> {:withheld, error}
        end

      _no_file ->
        :no_file
    end
  end

  @doc """
  Whether a copy at `path` and `commit` widens to `audience` within its
  sources (kumbukumbu#215): `:ok` (no record or code source, or every
  one still reaches), or `{:refused, refusal}`.
  """
  @spec widening(String.t(), String.t(), String.t() | nil, map()) :: :ok | {:refused, refusal()}
  def widening(resident_id, path, commit, audience) do
    case Citations.copy_source_sources(resident_id, path, commit) do
      [] ->
        :ok

      :unplaced ->
        {:refused, :unplaced}

      sources ->
        case members(audience) do
          [] -> {:refused, :no_audience}
          members -> each_source(resident_id, sources, audience, members)
        end
    end
  end

  defp each_source(resident_id, sources, audience, members) do
    Enum.reduce_while(sources, :ok, fn source, :ok ->
      with :ok <- labels_now(resident_id, audience, source),
           :ok <- read_again(resident_id, source, members) do
        {:cont, :ok}
      else
        refused -> {:halt, refused}
      end
    end)
  end

  defp labels_now(resident_id, audience, source) do
    labels = Citations.copy_source_labels_now(resident_id, source)

    file = %{
      classified: nil,
      ledger: Kumbukumbu.labels_ledger(labels),
      source: source.citation
    }

    case Kumbukumbu.delivery_check_file(resident_id, %{}, audience, file) do
      {:ok, _decision} -> :ok
      _withheld -> {:refused, {:labels, source, labels}}
    end
  end

  defp read_again(resident_id, source, members) do
    case Citations.copy_source_recheck(resident_id, source, members) do
      :ok -> :ok
      {:refused, :changed} -> {:refused, {:changed, source}}
      {:refused, :unreadable} -> {:refused, {:unreadable, source}}
    end
  end

  # Who receives it: a workspace's roster, else the house's members.
  defp members(%{kind: "workspace", id: id}), do: actors(Gaia.workspace_members(id))
  defp members(%{kind: "household", id: id}), do: actors(Gaia.household_members(id))
  defp members(_other), do: []

  defp actors(members) do
    for %{kind: kind, id: id} <- members,
        kind in ["resident", "witness", :resident, :witness],
        do: Actor.new(String.to_existing_atom(to_string(kind)), id)
  end
end
