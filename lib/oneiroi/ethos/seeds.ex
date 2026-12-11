defmodule Oneiroi.Ethos.Seeds do
  @moduledoc """
  The seedbed (spec §6.17, P37): dated, first-person, non-binding
  becomings, the resident's alone to plant, cite, wilt or graduate, and
  the witness's to read. The evidence drawer of the soul file's growth
  path: a seed cites the moments that evidenced it, and graduates by a
  receipted move toward a habit once its citations confirm it across
  the required days, or toward an evaluative kind with no such
  evidence asked. A seed may wilt without ceremony, which is what keeps
  a premature line out of the soul file.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Ethos.Commands
  alias Oneiroi.Ethos.Edge
  alias Oneiroi.Ethos.Error
  alias Oneiroi.Ethos.Store
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope

  @doc """
  Plants a seed in the resident's words, in any turn of hers (ethos#25,
  brain#176); returns its number. `origin` is the turn in flight,
  `%{session: key, turn: ref}`, recorded once as the seed's origin and
  never as a citation; nil when no turn is in flight.
  """
  @spec plant(String.t(), String.t(), Actor.t(), map() | nil) ::
          {:ok, pos_integer()} | {:error, term()}
  def plant(resident_id, text, %Actor{} = actor, origin \\ nil) do
    # The blank is refused before a number is minted, so a slip does not
    # burn a citeable number; the aggregate refuses it again regardless.
    with :ok <- resident_only(actor),
         :ok <- text_present(text),
         {:ok, number} <- Oneiroi.AgathosDaimon.mint_id(resident_id, "seed", actor) do
      command = %Commands.PlantSeed{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        number: number,
        text: text,
        origin: Edge.origin(origin)
      }

      with {:ok, _} <- Edge.dispatch(command), do: {:ok, number}
    end
  end

  @doc """
  Plants seeds carried from another platform's seedbed by an import
  (sima-qian#19): each `%{text, planted_at}` in order, under the
  resident's actor and at the instant given, so a seed keeps the day it
  was planted there and is numbered here. Returns how many.
  """
  @spec import_seeds(String.t(), [map()], Actor.t()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  def import_seeds(resident_id, seeds, %Actor{} = actor) when is_list(seeds) do
    with :ok <- resident_only(actor),
         do: Enum.reduce_while(seeds, {:ok, 0}, &plant_next(resident_id, &1, &2, actor))
  end

  defp plant_next(resident_id, seed, {:ok, n}, actor) do
    case planted(resident_id, seed, actor) do
      :ok -> {:cont, {:ok, n + 1}}
      error -> {:halt, error}
    end
  end

  defp planted(resident_id, %{text: text, planted_at: %DateTime{} = at}, actor) do
    with :ok <- text_present(text),
         {:ok, number} <- Oneiroi.AgathosDaimon.mint_id(resident_id, "seed", actor) do
      command = %Commands.PlantSeed{
        actor: actor,
        at: at,
        id: resident_id,
        number: number,
        text: text
      }

      with {:ok, _} <- Edge.dispatch(command), do: :ok
    end
  end

  @doc "Wilts an open seed, without ceremony."
  def wilt(resident_id, number, %Actor{} = actor) do
    with :ok <- resident_only(actor) do
      command = %Commands.WiltSeed{actor: actor, at: Clock.now(), id: resident_id, number: number}
      with {:ok, _} <- Edge.dispatch(command), do: :ok
    end
  end

  @doc "Graduates an open seed toward a habit (confirmed across `ETHOS_PROMOTION_CONFIRMATIONS` days), a portrait (across `ETHOS_PORTRAIT_DAYS`, ethos#21) or an evaluative kind, with a note."
  def graduate(resident_id, number, to_kind, to_id, note, %Actor{} = actor, door \\ %{}) do
    with :ok <- resident_only(actor),
         :ok <- graduation_target(resident_id, to_kind, to_id),
         :ok <- door_ok(resident_id, number, door[:door], door[:turn]) do
      command = %Commands.GraduateSeed{
        actor: actor,
        at: Clock.now(),
        note: note,
        id: resident_id,
        number: number,
        to_kind: to_kind,
        to_id: to_string(to_id),
        required: required(to_kind),
        door: door[:door]
      }

      with {:ok, _} <- Edge.dispatch(command), do: :ok
    end
  end

  @doc "The seed cites a moment that evidenced it: a turn (by ref) or a bookmark (by number, which must exist), with what the moment changed (P34) or nil."
  def cite(resident_id, number, kind, target_id, %Actor{} = actor, movement \\ nil) do
    with :ok <- resident_only(actor),
         :ok <- Edge.target_exists(resident_id, kind, target_id),
         {:ok, movement} <- Edge.movement(movement) do
      command = %Commands.CiteSeed{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        number: number,
        target_kind: kind,
        target_id: to_string(target_id),
        movement: movement,
        moment_day: moment_day(resident_id, kind, target_id)
      }

      with {:ok, _} <- Edge.dispatch(command), do: :ok
    end
  end

  @doc "What a seed cites: `%{kind, id}` per citation."
  def targets(resident_id, number) do
    resident_id
    |> Scope.resident(fn -> Store.citations("seed") end)
    |> Enum.filter(&(&1.number == number))
    |> Enum.map(&%{kind: &1.target_kind, id: &1.target_id})
  end

  @doc "One seed by its number, with its citations and days (ethos#27); refused by name when she has none by it."
  @spec seed(String.t(), integer()) :: {:ok, Store.Seed.t()} | {:error, term()}
  def seed(resident_id, number) do
    case Enum.find(seeds(resident_id), &(&1.number == number)) do
      nil ->
        {:error,
         Error.new(:ethos_no_such_seed, :ethos_seeds_open_absent,
           number: number,
           named: "you have no seed ##{number}"
         )}

      seed ->
        {:ok, seed}
    end
  end

  @doc """
  Her seeds whose words hold the phrase, as text with no model call
  (ethos#27), every state, by number, with their citations and days. A
  blank phrase is refused by name.
  """
  @spec search(String.t(), term()) :: {:ok, [Store.Seed.t()]} | {:error, term()}
  def search(resident_id, phrase) when is_binary(phrase) do
    case String.trim(phrase) do
      "" ->
        {:error, Error.new(:ethos_search_blank, :ethos_seeds_search_blank)}

      trimmed ->
        found =
          MapSet.new(
            Scope.resident(resident_id, fn -> Store.search_seeds(trimmed) end),
            & &1.number
          )

        {:ok, Enum.filter(seeds(resident_id), &MapSet.member?(found, &1.number))}
    end
  end

  def search(_resident_id, _phrase),
    do: {:error, Error.new(:ethos_search_blank, :ethos_seeds_search_not_text)}

  @doc "The seeds planted in `[from, to)`, by number: the night passes' notes name them with their origins (brain#176)."
  @spec planted_between(String.t(), DateTime.t(), DateTime.t()) :: [Store.Seed.t()]
  def planted_between(resident_id, from, to),
    do: Scope.resident(resident_id, fn -> Store.seeds_planted(from, to) end)

  @doc "Every seed with its citation count and the distinct days it was cited, by number."
  @spec seeds(String.t()) :: [Store.Seed.t()]
  def seeds(resident_id) do
    Scope.resident(resident_id, fn ->
      citations = Enum.group_by(Store.citations("seed"), & &1.number)

      Enum.map(Store.seeds(), fn s ->
        mine = Map.get(citations, s.number, [])

        %{
          s
          | citations: length(mine),
            days: mine |> Enum.map(&cited_day/1) |> Enum.uniq() |> length()
        }
      end)
    end)
  end

  # Toward a soul line the target is checked at the edge (a live line by
  # number); toward a position it cannot be, see `Edge.target_exists/3`.
  defp graduation_target(resident_id, "soul", to_id),
    do: Edge.target_exists(resident_id, "soul", to_id)

  # Toward a portrait the target is its file (ethos#21): one file under
  # portraits/, named for the person, never the census.
  defp graduation_target(_resident_id, "portrait", to_id) do
    if is_binary(to_id) and Regex.match?(~r{\Aportraits/[A-Za-z0-9][A-Za-z0-9._-]*\.md\z}, to_id) and
         to_id != "portraits/INDEX.md",
       do: :ok,
       else:
         {:error,
          Error.new(:ethos_target_invalid, :ethos_seeds_portrait_path_invalid,
            kind: "portrait",
            id: to_id
          )}
  end

  defp graduation_target(_resident_id, _to_kind, _to_id), do: :ok

  # A confirmation counts toward the day of the moment it cites (ethos#23),
  # so citing a past day (the backfill, sunna#59) counts that day; a
  # citation from before counts by its own instant.
  defp cited_day(%{moment_day: day}) when is_binary(day), do: day
  defp cited_day(%{at: at}), do: Date.to_iso8601(DateTime.to_date(at))

  # The day of the cited moment, in UTC as citations always counted: a
  # turn's first message, a bookmark's anchor; nil when it cannot be read.
  defp moment_day(resident_id, "turn", ref) do
    case Kumbukumbu.turn_messages(resident_id, to_string(ref)) do
      [%{sent_at: %DateTime{} = at} | _] -> Date.to_iso8601(DateTime.to_date(at))
      _none -> nil
    end
  end

  defp moment_day(resident_id, "bookmark", number) do
    with {n, ""} <- Integer.parse(to_string(number)),
         {:ok, %{anchor_at: %DateTime{} = at}, _span} <- Kumbukumbu.bookmark(resident_id, n) do
      Date.to_iso8601(DateTime.to_date(at))
    else
      _none -> nil
    end
  end

  defp moment_day(_resident_id, "journal", ref), do: Edge.journal_day(to_string(ref))

  defp moment_day(_resident_id, _kind, _target), do: nil

  # A door past the day count cites the turn that opens it (ethos#24):
  # his word is a turn whose first message is the witness's; a day about
  # them is a turn on a day the seed was cited, by the same clock the
  # count keeps (ethos#23). Recorded, and now checked; never prose.
  defp door_ok(_resident_id, _number, door, _turn) when door in [nil, "days"], do: :ok

  defp door_ok(resident_id, _number, "witness", turn) when is_binary(turn) do
    case Kumbukumbu.turn_messages(resident_id, turn) do
      [%{actor_kind: "witness"} | _] ->
        :ok

      _other ->
        {:error, Error.new(:ethos_door_unfounded, :ethos_seeds_witness_door_turn, turn: turn)}
    end
  end

  defp door_ok(resident_id, number, "conversation_for", turn) when is_binary(turn) do
    day = moment_day(resident_id, "turn", turn)
    seed = Enum.find(seeds_with_days(resident_id), &(&1.number == number))

    if day && seed && day in seed.cited_days,
      do: :ok,
      else:
        {:error,
         Error.new(:ethos_door_unfounded, :ethos_seeds_conversation_door_turn,
           turn: turn,
           day: day
         )}
  end

  defp door_ok(_resident_id, _number, door, _turn) when door in ["witness", "conversation_for"],
    do: {:error, Error.new(:ethos_door_unfounded, :ethos_seeds_door_turn_missing, door: door)}

  # An unknown door goes on to the aggregate, which names it.
  defp door_ok(_resident_id, _number, _door, _turn), do: :ok

  defp seeds_with_days(resident_id) do
    Scope.resident(resident_id, fn ->
      citations = Enum.group_by(Store.citations("seed"), & &1.number)

      Enum.map(Store.seeds(), fn s ->
        %{
          number: s.number,
          cited_days: citations |> Map.get(s.number, []) |> Enum.map(&cited_day/1)
        }
      end)
    end)
  end

  # The days a graduation asks: a portrait's own number, the habit's for the rest.
  defp required("portrait"), do: Config.fetch!(:ethos, :portrait_days)
  defp required(_kind), do: Config.fetch!(:ethos, :promotion_confirmations)

  defp resident_only(%Actor{kind: :resident}), do: :ok

  defp resident_only(%Actor{}),
    do: {:error, Error.new(:ethos_not_the_resident, :ethos_seeds_resident_only)}

  defp text_present(text) when is_binary(text) do
    if String.trim(text) == "",
      do: {:error, Error.new(:ethos_seed_text_invalid, :ethos_seeds_text_blank)},
      else: :ok
  end

  defp text_present(_other),
    do: {:error, Error.new(:ethos_seed_text_invalid, :ethos_seeds_text_not_a_string)}
end
