defmodule Oneiroi.Kumbukumbu.Letters.LetterEnvelopes do
  @moduledoc """
  Every house letter of a resident without its words (kumbukumbu/letters#2),
  a derived model (apsu#79) on the memory projection: a letter's
  envelope is what the late answers, the tick's wake checks and every
  thread or existence lookup read, and nothing of its text, labels or
  keepsake. A turn's reads (the inbox, a work run's waiting answers, a
  letter by number) are predicates of their own statements instead
  (`waiting/4` here, the memory store's unread read).

  Its durable values are the projection's own `kumbukumbu_house_letter`
  rows, read without text, so the model has no table of its own: a fold
  moves its head's version in the projection's commit and the memory
  layer reads the rows again on its next read.

  The transform is one, and pure: `envelope/1` is a sent letter's
  envelope and `columns/1` the row columns the projector writes from
  it; `fold/2` folds a sending, a read or a routing into a resident's
  envelopes by number, as the projector's three steps change her rows.
  The read's step stays one `update_all`, held to `fold/2` by a
  property test.
  """

  @behaviour Oneiroi.Derived

  import Ecto.Query, only: [from: 2, select_merge: 3]

  alias Oneiroi.Kumbukumbu.Events.Memory, as: Events
  alias Oneiroi.Kumbukumbu.MemoryStore
  alias Oneiroi.Kumbukumbu.MemoryStore.HouseLetter

  @key :letters

  # The columns an envelope is read from: every one but the words and
  # their labels, the keepsake, the writing turn and the link's details.
  @columns [
    :resident_id,
    :number,
    :from_name,
    :from_session,
    :to_name,
    :to_session,
    :in_reply_to,
    :sealed,
    :parties,
    :quiet,
    :answer,
    :notice_of,
    :step,
    :run,
    :meant_for,
    :by_kind,
    :sent_at,
    :read_by,
    :read_sessions,
    :read_at,
    :routed_at,
    :link
  ]

  @typedoc "A letter without its words: the columns above, the link's direction and number alone, and the notice that reported it."
  @type t :: %{atom() => term()}

  @impl true
  def name, do: "kumbukumbu_letter_envelopes"

  @impl true
  def model_version, do: 1

  @impl true
  def inputs, do: [Events.HouseLetterSent, Events.HouseLettersRead, Events.LetterRouted]

  @impl true
  def durable, do: :host

  @impl true
  def resident(%{id: id}) when is_binary(id), do: id
  def resident(_other), do: nil

  @impl true
  def keys(%{id: id}, _repo) when is_binary(id), do: {id, [@key]}
  def keys(_other, _repo), do: :none

  # The rows are the projection's, written beside this step; nothing to
  # fold here but the version.
  @impl true
  def fold(_state, _input, _repo), do: :recompute

  @impl true
  def compute(resident, keys, repo),
    do: if(@key in keys, do: from_durable(repo.all(durable_query(resident, keys))), else: [])

  @impl true
  def durable_query(resident, _keys),
    do:
      from(l in HouseLetter,
        where: l.resident_id == ^resident,
        order_by: l.number,
        select: map(l, ^@columns)
      )

  # Always the one key, so a resident with no letters reads as none
  # rather than as a value missing.
  @impl true
  def from_durable(rows), do: [{@key, rows |> Enum.map(&slim/1) |> noticed()}]

  @impl true
  def seed(_resident, _cursor, _limit, _repo), do: {[], :done}

  @doc "The key the resident's envelopes are held under."
  def key, do: @key

  @doc """
  Her envelopes from her rows, oldest first, in one statement and
  without text, each late answer with the notice that reported it
  (kumbukumbu#142). Runs under the caller's scope.
  """
  @spec load(String.t(), module()) :: [t()]
  def load(resident, repo) do
    [{@key, envelopes}] = compute(resident, [@key], repo)
    envelopes
  end

  @doc """
  The envelopes of the answers waiting at the work run key `key`
  (kumbukumbu#143, kumbukumbu/letters#2), oldest first, each with the
  notice that reported it: letters to exactly that key, from no
  conversation, recording one of `kinds`, unread for that key; the
  membership a predicate of the one statement, never a filter over her
  envelopes. Runs under the caller's scope.
  """
  @spec waiting(String.t(), String.t(), [String.t()], module()) :: [t()]
  def waiting(resident, key, kinds, repo) do
    from(l in HouseLetter,
      where: l.resident_id == ^resident and l.to_session == ^key and is_nil(l.from_session),
      where: fragment("?->>'kind'", l.answer) in ^kinds,
      where: not fragment("? = ANY(coalesce(?, '{}'))", ^key, l.read_sessions),
      order_by: l.number,
      select: map(l, ^@columns)
    )
    |> select_merge([l], ^%{noticed_as: MemoryStore.letter_noticed()})
    |> repo.all()
    |> Enum.map(&slim/1)
  end

  @doc "Envelopes by number as a list, oldest first, each late answer with its notice."
  @spec to_list(%{integer() => t()}) :: [t()]
  def to_list(by_number), do: by_number |> Map.values() |> Enum.sort_by(& &1.number)

  # Each late answer with the notice that reported it, the latest when
  # there are several: what the letters' reads have always shown.
  defp noticed(envelopes) do
    by_answer =
      for %{notice_of: n, number: k} when is_integer(n) <- envelopes, into: %{}, do: {n, k}

    Enum.map(envelopes, &Map.put(&1, :noticed_as, by_answer[&1.number]))
  end

  defp slim(envelope), do: Map.update!(envelope, :link, &link/1)

  # A link keeps its direction and the other copy's number alone.
  defp link(%{} = link), do: Map.take(link, ["direction", "number"])
  defp link(_none), do: nil

  ## The transform

  @doc """
  The row columns a sent letter's envelope is written as: the
  projector's `HouseLetterSent` step adds the words, labels, keepsake,
  link and writing turn beside them.
  """
  @spec columns(struct()) :: map()
  def columns(%Events.HouseLetterSent{} = e) do
    %{
      resident_id: e.id,
      number: e.number,
      from_name: e.from,
      from_session: e.from_session,
      to_name: e.to,
      to_session: Map.get(e, :to_session),
      in_reply_to: e.in_reply_to,
      sealed: Map.get(e, :sealed) == true,
      parties: Map.get(e, :parties),
      quiet: Map.get(e, :quiet) == true,
      run: Map.get(e, :run),
      meant_for: Map.get(e, :meant_for),
      answer: Map.get(e, :answer),
      notice_of: Map.get(e, :notice_of),
      step: Map.get(e, :step),
      by_kind: actor_kind(e.actor),
      sent_at: e.at
    }
  end

  @doc "A sent letter's envelope, before anyone has read or routed it."
  @spec envelope(struct()) :: t()
  def envelope(%Events.HouseLetterSent{} = e) do
    e
    |> columns()
    |> Map.merge(%{
      read_by: [],
      read_sessions: [],
      read_at: nil,
      routed_at: nil,
      link: link(Map.get(e, :link)),
      noticed_as: nil
    })
  end

  @doc "The columns a routing sets on its letter (kumbukumbu#169)."
  @spec routed(struct()) :: keyword()
  def routed(%Events.LetterRouted{} = e),
    do: [to_session: e.to_session, step: e.step, routed_at: e.at]

  @doc "The key a read by key is kept under (kumbukumbu#137), as a list: none on a read by name."
  @spec read_sessions(struct()) :: [String.t()]
  def read_sessions(%Events.HouseLettersRead{} = e) do
    case Map.get(e, :session) do
      session when is_binary(session) -> [session]
      _by_name -> []
    end
  end

  @doc """
  The one transform: `envelopes`, by number, after `event`. A sending
  puts its envelope (a number already held is kept, as the row's insert
  keeps it) and marks the answer a notice reports; a read appends its
  reader's name to each named letter, duplicates kept, and its key when
  by key, and keeps the first instant; a routing sets the letter's key,
  step and when.
  """
  @spec fold(%{integer() => t()}, struct()) :: %{integer() => t()}
  def fold(envelopes, %Events.HouseLetterSent{number: n} = e) do
    if Map.has_key?(envelopes, n) do
      envelopes
    else
      envelopes = Map.put(envelopes, n, envelope(e))

      case Map.get(e, :notice_of) do
        answer when is_integer(answer) and is_map_key(envelopes, answer) ->
          Map.update!(envelopes, answer, &%{&1 | noticed_as: n})

        _none ->
          envelopes
      end
    end
  end

  def fold(envelopes, %Events.HouseLettersRead{} = e) do
    sessions = read_sessions(e)

    Enum.reduce(Enum.uniq(e.numbers), envelopes, fn n, acc ->
      case acc do
        %{^n => l} ->
          Map.put(acc, n, %{
            l
            | read_by: (l.read_by || []) ++ [e.by],
              read_sessions: (l.read_sessions || []) ++ sessions,
              read_at: l.read_at || e.at
          })

        _absent ->
          acc
      end
    end)
  end

  def fold(envelopes, %Events.LetterRouted{number: n} = e) do
    case envelopes do
      %{^n => l} -> Map.put(envelopes, n, Map.merge(l, Map.new(routed(e))))
      _absent -> envelopes
    end
  end

  defp actor_kind(%{} = actor) do
    case Map.get(actor, :kind) || Map.get(actor, "kind") do
      nil -> nil
      kind -> to_string(kind)
    end
  end

  defp actor_kind(_other), do: nil
end
