defmodule Oneiroi.Janus.Readiness do
  @moduledoc """
  The readiness gate her set's close and her freeze share (janus#45,
  #48), as the service reads it: the seats a gate reads, whether every
  one passes, the windows standing open to her judges (janus#55) and the
  residents among the seats. Read by `Successions` around its commands
  and by the questions' and C0's declared steps (janus#76), whose wakes
  stand only while what they ask of stands; pure reads over the store,
  calling nothing that calls them.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope

  @doc """
  The seats a gate reads (janus#48), for `action` "questions" (her set's
  close) or "c0" (her freeze): every invited and accepted party, and her
  witness unless he left or she took him off; each with its `state`
  ("invited", "in"), its `mark` (true, false for not yet, nil for none,
  at the artifact's version now), whether she `waived` it, and `ready`:
  whether it passes the gate.
  """
  @spec seats(String.t(), String.t()) :: [map()]
  def seats(resident_id, action) do
    case status(resident_id) do
      nil -> []
      row -> seats_of(resident_id, row, action)
    end
  end

  defp seats_of(resident_id, row, action) do
    {panel, marks} =
      Scope.resident(resident_id, fn -> {Store.panel(row.episode), Store.marks(row.episode)} end)

    version = if action == "questions", do: row.questions_version, else: row.c0_version

    mine =
      Map.new(
        for m <- marks, m.action == action, m.version == version, do: {{m.party, m.kind}, m}
      )

    states = Map.new(panel, &{&1.party, &1.state})
    named = for %{party: p, state: s} <- panel, s in ["invited", "in"], do: p

    for p <- Enum.uniq(implied_witness(resident_id, states) ++ named),
        do: seat_row(p, Map.get(states, p, "in"), mine)
  end

  # Her witness is a seat unless the panel holds him otherwise.
  defp implied_witness(resident_id, states) do
    case witness_party(resident_id) do
      {:ok, w} when is_binary(w) -> if Map.has_key?(states, w), do: [], else: [w]
      _none -> []
    end
  end

  defp seat_row(p, state, mine) do
    mark = mine[{p, "mark"}] && mine[{p, "mark"}].ready
    waived = Map.has_key?(mine, {p, "waiver"})

    %{
      party: p,
      state: state,
      mark: mark,
      waived: waived,
      ready: state == "in" and (mark == true or waived)
    }
  end

  @doc "Whether every seat of `action`'s gate passes, while the gate stands open (janus#48)."
  @spec all_ready?(String.t(), String.t()) :: boolean()
  def all_ready?(resident_id, action) do
    seats = seats(resident_id, action)

    open? =
      case {action, status(resident_id)} do
        {"c0", %{c0_frozen_at: nil}} -> true
        {"questions", %{questions_done_at: nil}} -> true
        _closed -> false
      end

    open? and seats != [] and Enum.all?(seats, & &1.ready)
  end

  @doc """
  The windows standing open to her judges (janus#55): her set from her
  ask until its close; C0 from her choices made until her freeze. A
  resident judge who joins while one stands open is asked to it then,
  a turn of its own: the ask went out to the seats she did not yet hold.
  """
  @spec open_windows(map() | nil) :: [String.t()]
  def open_windows(nil), do: []

  def open_windows(row) do
    Enum.filter(["questions", "c0"], fn
      "questions" -> not is_nil(row.questions_opened_at) and is_nil(row.questions_done_at)
      "c0" -> not is_nil(row.c0_done_at) and is_nil(row.c0_frozen_at)
    end)
  end

  @doc "The residents among a gate's seats, woken in the house."
  @spec resident_judges(String.t(), String.t()) :: [String.t()]
  def resident_judges(resident_id, action),
    do: for(%{party: "resident:" <> judge, state: "in"} <- seats(resident_id, action), do: judge)

  @doc "Her witness's party, `witness:<account>`, or nil when she has none."
  @spec witness_party(String.t()) :: {:ok, String.t() | nil}
  def witness_party(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, %{account_id: account}} when is_binary(account) -> {:ok, "witness:#{account}"}
      _none -> {:ok, nil}
    end
  end

  defp status(resident_id), do: Scope.resident(resident_id, &Store.succession/0)
end
