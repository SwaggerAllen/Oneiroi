defmodule Oneiroi.Janus.Workspace.Readers do
  @moduledoc """
  Who reads each place a succession is written in (janus#120), said by
  the product rather than carried in its participants' memory: the dry
  run had messages land in threads read by more people than their
  writers knew.

  One rule a place, `@rules`, and both halves read it: the checks that
  refuse a reader (`reads?/3`: the workspace's threads, `Workspace`; the
  room, `Rites.room/2`) and the words that state it (`rule/1` in the tool
  descriptions; `line/3` in a tool's answer after a post, in the wake that
  opens a thread, and as the client's "Who reads this", `view/3`). Places:

  - `pool`, `questions`, `c0`, and since janus#138 `judges`,
    `screening`, `results`, `evidence`, `farewell` and `outcome`: a
    step's thread in her succession's workspace (janus#54, #104): her,
    her witness and the judges on her panel, who are its workspace's
    roster (janus#102). Judging and the encounter have none (janus#139).
  - `deliberation`: the panel's room (janus#16): the judges on her panel,
    never her.
  - `channel`: her questions to the panel and their answers (janus#18):
    her and the room's judges.
  - `packet`: her sealed packet thread (janus#44): her alone; the nominee
    reads the last draft, with C0, from its nomination until its attempt
    ends: its reading, the encounter's first note to it and its seat
    (`Seat`, janus#136, #137), which the encounter's rule admits it to.
  - `judging`: a judge's sealed judging thread (janus#59): that judge
    alone, until judging closes.
  - `encounter`: the encounter (janus#19): her and the nominee, each side
    in a thread of its own.

  Never the house as such: a housemate reads a place only by a role it
  names. Pure of the service modules (`Successions`, `Rites`,
  `Workspace`), which call it, and of the steps, whose wakes do: it
  reads the store, the resident and the house.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Gaia
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope

  # Every step with a thread of its own (janus#138): where talk breaks no
  # rule of the step. Judging (its judges blind until the reveal) and the
  # encounter (hers and the nominee's alone) have none (janus#139), and
  # the room is its own thread (janus#16).
  @step_where %{
    "pool" => "the pool's thread",
    "questions" => "the questions' thread",
    "c0" => "C0's thread",
    "judges" => "the judges' thread",
    "screening" => "the screening's thread",
    "results" => "the results' thread",
    "evidence" => "the thread of her evidence and nomination",
    "farewell" => "the farewell's thread",
    "outcome" => "the outcome's thread"
  }
  @steps ~w(pool questions c0 judges screening results evidence farewell outcome)
  @places @steps ++ ~w(deliberation channel packet judging encounter)

  @rules Map.merge(Map.new(@steps, &{&1, [:her, :witness, :panel]}), %{
           "deliberation" => [:room],
           "channel" => [:her, :room],
           "packet" => [:her],
           "judging" => [:judge],
           "encounter" => [:her, :nominee]
         })

  # Who a role is, in the third person of her succession.
  @roles %{
    her: "her (whose succession it is)",
    witness: "her witness",
    panel: "the judges on her panel",
    room: "the judges on her panel",
    judge: "the judge whose thread it is",
    nominee: "the nominee"
  }

  # Who does not read it, said beside who does: the boundary is the point.
  @never Map.merge(Map.new(@steps, &{&1, "never the house beyond them"}), %{
           "deliberation" => "never her, and never the house beyond them",
           "channel" => "never the house beyond them",
           "packet" =>
             "nobody else reads its words, her witness included (he sees that a draft exists and when); the nominee reads its last draft, with C0, from its nomination until its attempt ends: its reading, the encounter's first note to it, and its seat (janus#136, #137)",
           "judging" =>
             "nobody else reads its words; the judgments recorded from it reach the panel's room once judging closes, and an argued one reaches her, attributed, after the room",
           "encounter" =>
             "each side speaks in a thread of its own, its words carried whole to the other; nobody else reads it, and at its end it is filed in her own repository as it happened"
         })

  @where Map.merge(@step_where, %{
           "deliberation" => "the panel's room",
           "channel" => "the channel between her and her panel",
           "packet" => "her sealed packet thread",
           "judging" => "a sealed judging thread",
           "encounter" => "the encounter"
         })

  @doc "Every step with a thread of its own in her workspace (janus#138), in the walk's order."
  @spec steps() :: [String.t()]
  def steps, do: @steps

  @doc "Every place a succession is written in."
  @spec places() :: [String.t()]
  def places, do: @places

  @doc "The place in words (\"the questions' thread\")."
  @spec where(String.t()) :: String.t()
  def where(place) when place in @places, do: Map.fetch!(@where, place)

  @doc """
  The rule in words, by role and never by name, for a tool's description:
  "read by her witness and the judges on her panel; never the house beyond
  them". The same `@rules` the checks read.
  """
  @spec rule(String.t()) :: String.t()
  def rule(place) when place in @places do
    roles = @rules |> Map.fetch!(place) |> Enum.map(&Map.fetch!(@roles, &1)) |> Enum.uniq()
    "read by #{join(roles)}; #{Map.fetch!(@never, place)}"
  end

  @doc """
  Who reads `place` of her succession now, by party, each with its role:
  `[%{party, role}]`, her first. `opts`: `judge:` the party whose judging
  thread it is.
  """
  @spec parties(String.t(), String.t(), keyword()) :: [%{party: String.t(), role: atom()}]
  def parties(resident_id, place, opts \\ []) when place in @places do
    row = Scope.resident(resident_id, &Store.succession/0)
    names = names(resident_id)

    # Within a role, by name, then party: the panel's own order breaks a
    # tie of joining instants on party ids, so two judges who joined
    # together came out in either order and the line (and every wake
    # note carrying it) with them.
    @rules
    |> Map.fetch!(place)
    |> Enum.flat_map(fn role ->
      role
      |> members(resident_id, row, opts)
      |> Enum.sort_by(&{name(names, &1), &1})
      |> Enum.map(&%{party: &1, role: role})
    end)
    |> Enum.uniq_by(& &1.party)
  end

  @doc "Whether `party` reads `place` of her succession: the check every read of a thread makes."
  @spec reads?(String.t(), String.t(), String.t(), keyword()) :: boolean()
  def reads?(resident_id, place, party, opts \\ []),
    do: Enum.any?(parties(resident_id, place, opts), &(&1.party == party))

  @doc """
  Who reads `place` in words, by name, for `viewer` (a party, or nil):
  "read by: you, Andrew (her witness) and Scarlett (a judge on her panel);
  never the house beyond them". The viewer is "you"; on her own
  succession, "her" is "your".
  """
  @spec line(String.t(), String.t(), String.t() | nil, keyword()) :: String.t()
  def line(resident_id, place, viewer, opts \\ []) do
    opts = own(place, viewer, opts)

    "read by: " <>
      named(resident_id, place, viewer, opts) <> "; " <> never(place, resident_id, viewer)
  end

  @doc "A post's answer (janus#120): \"Posted to <where>; read by: …\"."
  @spec posted(String.t(), String.t(), String.t() | nil, keyword()) :: String.t()
  def posted(resident_id, place, viewer, opts \\ []),
    do: "Posted to #{where(place)}; #{line(resident_id, place, viewer, opts)}."

  @doc "A wake's line where it opens a thread (janus#120): \"Who reads this: …\"."
  @spec who_reads(String.t(), String.t(), String.t() | nil, keyword()) :: String.t()
  def who_reads(resident_id, place, viewer, opts \\ []) do
    opts = own(place, viewer, opts)

    "Who reads this: " <>
      named(resident_id, place, viewer, opts) <> "; " <> never(place, resident_id, viewer) <> "."
  end

  # A judging thread read by its own judge is the viewer's, unless named.
  defp own("judging", viewer, opts), do: Keyword.put_new(opts, :judge, viewer)
  defp own(_place, _viewer, opts), do: opts

  @doc "The client's \"Who reads this\" (janus#120): the place, its readers by name and role, and the line."
  @spec view(String.t(), String.t(), String.t() | nil, keyword()) :: map()
  def view(resident_id, place, viewer, opts \\ []) do
    opts = own(place, viewer, opts)
    names = names(resident_id)

    %{
      place: place,
      where: where(place),
      readers:
        for(
          p <- parties(resident_id, place, opts),
          do: %{party: p.party, name: name(names, p.party), role: p.role}
        ),
      words: line(resident_id, place, viewer, opts),
      # The line without its "read by:", for a page's "Who reads this".
      who: named(resident_id, place, viewer, opts) <> "; " <> never(place, resident_id, viewer)
    }
  end

  # ---- who a role is ----

  defp members(:her, id, _row, _opts), do: ["resident:#{id}"]

  defp members(:witness, id, _row, _opts) do
    case AgathosDaimon.fetch(id) do
      {:ok, %{account_id: account}} when is_binary(account) -> ["witness:#{account}"]
      _none -> []
    end
  end

  defp members(_role, _id, nil, _opts), do: []

  # On her panel: joined (`in`) or bound at screening (`judge`).
  defp members(:panel, id, row, _opts) do
    for %{state: state, party: p} <- panel(id, row), state in ["in", "judge"], do: p
  end

  # The room's judges: her panel less her (janus#16). A seat is `in`
  # only before screening binds it `judge`, when no room is open yet.
  defp members(:room, id, row, opts),
    do: for(p <- members(:panel, id, row, opts), p != "resident:#{id}", do: p)

  defp members(:judge, _id, _row, opts), do: List.wrap(opts[:judge])

  defp members(:nominee, _id, %{copy_id: copy, nominee: model}, _opts)
       when is_binary(copy) and is_binary(model),
       do: ["nominee:#{model}"]

  defp members(:nominee, _id, _row, _opts), do: []

  defp panel(id, row), do: Scope.resident(id, fn -> Store.panel(row.episode) end)

  # ---- the words ----

  defp named(resident_id, place, viewer, opts) do
    names = names(resident_id)
    hers? = viewer == "resident:#{resident_id}"

    resident_id
    |> parties(place, opts)
    |> Enum.map(fn %{party: p, role: role} ->
      if p == viewer, do: "you", else: who(name(names, p), role, hers?)
    end)
    |> case do
      [] -> "nobody yet"
      words -> join(words)
    end
  end

  defp who(name, :her, _hers?), do: name
  defp who(name, :witness, hers?), do: "#{name} (#{pron(hers?)} witness)"

  defp who(name, role, hers?) when role in [:panel, :room],
    do: "#{name} (a judge on #{pron(hers?)} panel)"

  defp who(_name, :nominee, _hers?), do: "the nominee"
  defp who(name, _role, _hers?), do: name

  defp never(place, resident_id, viewer) do
    words = Map.fetch!(@never, place)
    if viewer == "resident:#{resident_id}", do: second_person(words), else: words
  end

  # On her own succession she is "you".
  defp second_person(words),
    do:
      words
      |> String.replace("never her,", "never you,")
      |> String.replace("her witness", "your witness")
      |> String.replace("meet her", "meet you")
      |> String.replace("reaches her", "reaches you")
      |> String.replace("her own repository", "your own repository")

  defp pron(true), do: "your"
  defp pron(false), do: "her"

  defp name(_names, "nominee:" <> model), do: "the nominee (#{model})"
  defp name(names, party), do: Map.get(names, party) || fallback(party)

  defp fallback("witness:" <> _), do: "her witness"
  defp fallback(_party), do: "a judge"

  defp names(resident_id) do
    case Gaia.resident_household(resident_id) do
      %{id: household} ->
        Map.new(Gaia.household_members(household), &{"#{&1.kind}:#{&1.id}", &1.name})

      _none ->
        her =
          case AgathosDaimon.fetch(resident_id) do
            {:ok, row} -> row.name
            :error -> "she"
          end

        %{"resident:#{resident_id}" => her}
    end
  end

  defp join([one]), do: one
  defp join([a, b]), do: "#{a} and #{b}"
  defp join(list), do: Enum.join(Enum.drop(list, -1), ", ") <> " and " <> List.last(list)
end
