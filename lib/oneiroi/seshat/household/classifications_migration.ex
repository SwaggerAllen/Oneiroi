defmodule Oneiroi.Seshat.Household.ClassificationsMigration do
  @moduledoc """
  A house's legacy `CLASSIFICATIONS.json` moved into its units' own
  front matter (seshat/household#23), once, under the house's lock: each
  unit whose file carries no classification yet gets its latest act's
  result there, and the acts file goes, in one commit under the
  platform's name. Every file it writes keeps its revision
  (seshat/workspace#3), so each unit's state, domains and labels are
  what they were. A house with no acts file has nothing to move, so a
  second run, or a run on a house that never had one, changes nothing.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Seshat.Household.Units
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.Workspace

  @key "classification"

  @doc "Moves the house's acts into its units' front matter: `:ok`, `:absent` when it has none, or the refusal."
  @spec migrate(String.t()) :: :ok | :absent | {:error, term()}
  def migrate(house_id) do
    w = Workspace.house(house_id)
    Workspace.under_lock(w, &move(w, &1))
  end

  defp move(w, view) do
    acts = Units.acts_path()

    case Workspace.present_paths(view, [acts]) do
      [] ->
        :absent

      [_held] ->
        shas = Workspace.file_shas(view)
        rows = for r <- Units.enumerate(w, view), owed?(view, r), do: r

        puts =
          for r <- rows do
            text = Workspace.file(view, r.file)

            {:put, r.file, Library.platform_matter_put(text, @key, r.classification),
             shas[r.file]}
          end

        keep = Map.new(rows, &{&1.file, &1.revision})
        changes = puts ++ [{:delete, acts, shas[acts]}]
        message = Workspace.classification_subject() <> "s: front matter from " <> acts

        case Workspace.commit(
               view,
               changes,
               message,
               Workspace.commit_author(w, Actor.platform()),
               keep
             ) do
          {:ok, _sha} -> :ok
          {:error, _} = refused -> refused
        end
    end
  end

  # A unit whose classification is still only the acts file's: its file
  # is there, has a revision to keep and carries none of its own.
  defp owed?(view, r) do
    is_map(r.classification) and is_binary(r.revision) and is_binary(r.file) and
      case Workspace.file(view, r.file) do
        nil -> false
        text -> is_nil(Library.platform_matter_get(text, @key))
      end
  end
end
