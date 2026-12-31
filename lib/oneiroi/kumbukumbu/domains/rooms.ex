defmodule Oneiroi.Kumbukumbu.Domains.Rooms do
  @moduledoc """
  Domains per message (P23-R1, kumbukumbu#72): the one place that says
  which domain a conversation is in now, which a memory is in, and what
  retrieval does across the line.

  A domain is a pair, `%{person: "account:<id>" | "resident:<id>",
  domain: slug}`: whose life, and which part of it. nil is the common
  room. A message takes its domain as it lands, by precedence: the tag a
  party gave its turn, else the conversation's current domain (the last
  one named in it, carried forward to every untagged message after it,
  incoming and outgoing), else the common room. Her reply is in the
  domain of the message it answers, since both are one turn. Named by
  people, never detected.

  Retrieval hints rather than walls: a memory of the current domain or
  the common room may be put in front of her; one of another domain that
  ranks in is named as a door, by its number and domain alone, and never
  shown; her deliberate reach (`bookmark_open`, a transcript read, a
  search across domains) is never scoped. A wall is a contract term
  (agathos-daimon#45): it closes the door for the pair it names, never
  her reach.
  """

  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 1]

  alias Oneiroi.Kumbukumbu.ConversationStore.Session
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @type t :: %{person: String.t(), domain: String.t()} | nil

  # The kinds held with the witness; every other kind is hers alone, and
  # a domain in it is of her life.
  @with_witness ~w(main adapter imported)

  @doc """
  The conversation's current domain: the last one a party named in it,
  else nil. A session that opened with a domain before P23-R1 counts it
  as named at its opening, with its counterpart as the person.
  """
  @spec current(String.t(), String.t() | nil) :: t()
  def current(_resident_id, nil), do: nil

  def current(resident_id, session_key) do
    Scope.resident(resident_id, fn ->
      Repo.one(from(s in Session, where: ^tenant(:both), where: s.key == ^session_key))
    end)
    |> of_session(resident_id)
  end

  @doc "A session row's current domain (`current/2` without the read)."
  @spec of_session(map() | nil, String.t()) :: t()
  def of_session(nil, _resident_id), do: nil

  def of_session(%{current_set: true} = s, _resident_id),
    do: pair(s.current_person, s.current_domain)

  def of_session(%{domain: domain} = s, resident_id) when is_binary(domain),
    do: pair(counterpart(s, resident_id), domain)

  def of_session(_session, _resident_id), do: nil

  @doc "Whose life a session's messages are, unless a tag says another: the witness's for a conversation with him, hers for her own."
  @spec counterpart(map(), String.t()) :: String.t()
  def counterpart(%{kind: kind, account_id: account}, _resident_id)
      when kind in @with_witness and is_binary(account),
      do: "account:" <> account

  def counterpart(_session, resident_id), do: "resident:" <> resident_id

  @doc "A pair, or nil for the common room."
  @spec pair(String.t() | nil, String.t() | nil) :: t()
  def pair(_person, nil), do: nil
  def pair(nil, _domain), do: nil
  def pair(person, domain), do: %{person: person, domain: domain}

  @doc """
  Each memory with its domain, by its anchor turn (`session_key`,
  `anchor_ref`): the domain its messages carry, else, for a turn not yet
  captured (a bookmark made inside it), its conversation's current one.
  Read under the resident's scope.
  """
  @spec attach(String.t(), [map()]) :: [map()]
  def attach(_resident_id, []), do: []

  def attach(resident_id, memories) do
    pairs =
      memories
      |> Enum.filter(&(is_binary(&1.session_key) and is_binary(&1.anchor_ref)))
      |> Enum.map(&{&1.session_key, &1.anchor_ref})
      |> Enum.uniq()

    keys = memories |> Enum.map(& &1.session_key) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    {by_turn, sessions} =
      Scope.resident(resident_id, fn ->
        {anchor_domains(resident_id, pairs),
         Map.new(
           Repo.all(from(s in Session, where: ^tenant(:both), where: s.key in ^keys)),
           &{&1.key, &1}
         )}
      end)

    Enum.map(memories, fn m ->
      key =
        case Map.fetch(by_turn, {m.session_key, m.anchor_ref}) do
          {:ok, {person, domain}} -> pair(person, domain)
          :error -> of_session(sessions[m.session_key], resident_id)
        end

      Map.put(m, :domain_key, key)
    end)
  end

  @doc """
  One turn's current tag, including a tag awaiting capture (kumbukumbu#72).
  An uncaptured, untagged turn is distinct from a captured common-room
  turn. The caller may have kept its room while the turn was open.
  """
  @spec for_turn(String.t(), String.t(), String.t()) :: {:ok, t()} | :missing
  def for_turn(id, key, ref) do
    Scope.resident(id, fn ->
      case Map.fetch(anchor_domains(id, [{key, ref}]), {key, ref}) do
        {:ok, {person, domain}} -> {:ok, pair(person, domain)}
        :error -> pending(id, key, ref)
      end
    end)
  end

  defp pending(id, key, ref) do
    case Repo.one(from(s in Session, where: ^tenant(:both), where: s.key == ^key)) do
      %{current_turn_ref: ^ref} = session -> {:ok, of_session(session, id)}
      _ -> :missing
    end
  end

  # Each anchor turn's domain off any one of its messages: a turn's
  # messages share its domain, so one row answers for the turn. Read by
  # the resident's own index on (resident_id, turn_ref), one probe per
  # anchor, rather than every message of every anchor turn sorted and
  # thinned, which grew with the turns' length.
  @anchor_domains """
  SELECT p.k, p.r, m.domain_person, m.domain
  FROM unnest($1::text[], $2::text[]) AS p(k, r)
  CROSS JOIN LATERAL (
    SELECT k0.domain_person, k0.domain
    FROM kumbukumbu_message AS k0
    WHERE k0.resident_id = $3 AND k0.turn_ref = p.r AND k0.session_key = p.k
    LIMIT 1
  ) AS m
  """

  defp anchor_domains(_resident_id, []), do: %{}

  # sobelow_skip ["SQL.Query"]
  defp anchor_domains(resident_id, pairs) do
    {keys, refs} = Enum.unzip(pairs)

    @anchor_domains
    |> Repo.query!([keys, refs, Ecto.UUID.dump!(resident_id)])
    |> Map.get(:rows)
    |> Map.new(fn [key, ref, person, domain] -> {{key, ref}, {person, domain}} end)
  end

  @doc "Whether a memory of `key` may be put in front of a turn in `current`: its own domain, or the common room."
  @spec in_domain?(t(), t() | :all) :: boolean()
  def in_domain?(nil, _current), do: true
  # Her own deliberate reach crosses every domain of hers (kumbukumbu/retrieval#14).
  def in_domain?(_key, :all), do: true
  def in_domain?(key, current), do: key == current

  @doc "A domain in words, for a door or a line: its slug, or the common room."
  @spec name(t()) :: String.t()
  def name(nil), do: "the common room"
  def name(%{domain: domain}), do: domain

  @doc "The door a memory of another domain is named by (P23-R1 §2): its number and domain, never its words."
  @spec door(String.t(), pos_integer() | String.t(), t()) :: String.t()
  def door(kind, number, key),
    do: "nearby: #{kind} ##{number} (#{name(key)}), another domain; open it if you want it"
end
