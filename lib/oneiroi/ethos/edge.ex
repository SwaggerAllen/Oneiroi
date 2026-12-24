defmodule Oneiroi.Ethos.Edge do
  @moduledoc """
  The command edge the seeds and the habits share: the dispatch, which
  wraps any failure that is not the aggregate's own refusal, and the check that a
  citation's target exists in memory. Its own module because habits
  reach seeds (a habit's definition graduates its seed) and seeds would
  otherwise reach habits for these, which is the runtime cycle the
  cycles gate refuses.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Ethos.Error
  alias Oneiroi.Ethos.Router
  alias Oneiroi.Kumbukumbu

  # A bookmark is memory's row; its existence is checked at the command
  # edge, since the aggregate no longer sees memory's state (P38).
  @doc "Whether a citation's target exists: a turn by ref, or a bookmark by number in memory."
  def target_exists(resident_id, "bookmark", target_id) do
    with {:ok, number} <- integer(target_id),
         {:ok, _b, _span} <- Kumbukumbu.bookmark(resident_id, number) do
      :ok
    else
      _other ->
        {:error,
         Error.new(:ethos_target_invalid, :ethos_edge_bookmark_absent,
           kind: "bookmark",
           id: target_id
         )}
    end
  end

  def target_exists(_resident_id, "turn", target_id) when is_binary(target_id), do: :ok

  # A journal row, `<day>/<n>` (ethos#24), is checked for its form alone,
  # as a turn ref is: the journal is the library's, which reads this
  # system, so the row itself cannot be looked up from here.
  def target_exists(_resident_id, "journal", target_id) do
    if journal_day(target_id),
      do: :ok,
      else:
        {:error,
         Error.new(:ethos_target_invalid, :ethos_edge_journal_ref_invalid,
           kind: "journal",
           id: target_id
         )}
  end

  # A graduation toward a soul line names a live line of the soul file
  # (agathos-daimon#27); a position cannot be checked the same way, since
  # judgement reads this system and not the reverse.
  def target_exists(resident_id, "soul", target_id) do
    with {:ok, number} <- integer(target_id),
         %{} <- Enum.find(AgathosDaimon.soul_lines(resident_id), &(&1.number == number)) do
      :ok
    else
      _other ->
        {:error,
         Error.new(:ethos_target_invalid, :ethos_edge_soul_line_absent,
           kind: "soul",
           id: target_id
         )}
    end
  end

  def target_exists(_resident_id, kind, target_id),
    do:
      {:error,
       Error.new(:ethos_target_invalid, :ethos_edge_target_kind_unknown,
         kind: kind,
         id: target_id
       )}

  @doc "The day of a journal ref, `<day>/<n>`, or nil when it is not one."
  @spec journal_day(term()) :: String.t() | nil
  def journal_day(ref) do
    with ref when is_binary(ref) <- ref,
         [day, n] <- String.split(ref, "/"),
         {:ok, _date} <- Date.from_iso8601(day),
         {number, ""} when number > 0 <- Integer.parse(n) do
      day
    else
      _not_a_ref -> nil
    end
  end

  @doc """
  A record's origin turn (ethos#25, #26), string-keyed as the log holds
  it: `%{"session" => key, "turn" => ref}` from the turn in flight given
  with atom or string keys; nil when no turn ref is given.
  """
  @spec origin(term()) :: %{String.t() => String.t() | nil} | nil
  def origin(%{} = given) do
    turn = Map.get(given, :turn) || Map.get(given, "turn")
    session = Map.get(given, :session) || Map.get(given, "session")

    if is_binary(turn) and turn != "",
      do: %{"session" => if(is_binary(session), do: session), "turn" => turn},
      else: nil
  end

  def origin(_none), do: nil

  @movement_fields ~w(stance intention resume)
  # A phrase, not a paragraph: the movement rides an exemplar line in
  # the brain's prefix, and the bound is a guess at what one line holds.
  @movement_chars 255

  @doc """
  A citation's movement (spec §6.17, P34 under P38): nil, or a map of
  `stance`, `intention` and `resume`, any subset, each a phrase, keys
  as strings or atoms; `{:ok, movement}` string-keyed with the blank
  ones dropped (nil when none is left), or `{:error, reason}`.
  """
  def movement(nil), do: {:ok, nil}

  def movement(%{} = given) do
    pairs = Enum.map(given, fn {k, v} -> {to_string(k), v} end)

    cond do
      Enum.any?(pairs, fn {k, _v} -> k not in @movement_fields end) ->
        {:error, Error.new(:ethos_movement_invalid, :ethos_edge_movement_field_unknown)}

      Enum.any?(pairs, fn {_k, v} -> not (is_nil(v) or is_binary(v)) end) ->
        {:error, Error.new(:ethos_movement_invalid, :ethos_edge_movement_not_text)}

      Enum.any?(pairs, fn {_k, v} -> is_binary(v) and String.length(v) > @movement_chars end) ->
        {:error, Error.new(:ethos_movement_invalid, :ethos_edge_movement_too_long)}

      true ->
        kept =
          pairs |> Enum.reject(fn {_k, v} -> is_nil(v) or String.trim(v) == "" end) |> Map.new()

        {:ok, if(map_size(kept) == 0, do: nil, else: kept)}
    end
  end

  def movement(_other),
    do: {:error, Error.new(:ethos_movement_invalid, :ethos_edge_movement_not_a_map)}

  defp integer(n) when is_integer(n), do: {:ok, n}

  defp integer(s) when is_binary(s) do
    case Integer.parse(s) do
      {n, ""} -> {:ok, n}
      _other -> :error
    end
  end

  defp integer(_other), do: :error

  @doc """
  Dispatches to the character aggregate. Its refusals are this system's
  sited errors already and pass through. A habit's name past its bound,
  when it is the middleware's only refusal, is the name refused with the
  length sent (ethos#20); anything else (the middleware's other refusals,
  an event-store failure) is wrapped here, once.
  """
  def dispatch(command) do
    case Router.dispatch(command) do
      {:ok, events} ->
        {:ok, events}

      {:error, %Error{}} = refused ->
        refused

      {:error, {:refused, [:name_too_long]}} ->
        {:error,
         Error.new(:ethos_name_invalid, :ethos_edge_name_too_long,
           named: "the name given is #{String.length(command.name)} characters"
         )}

      {:error, reason} ->
        {:error, Error.caught(:ethos_dispatch_failed, :ethos_edge_dispatch_failed, reason)}
    end
  end
end
