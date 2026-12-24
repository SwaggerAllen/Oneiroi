defmodule Oneiroi.Kumbukumbu.Findings do
  @moduledoc """
  Who reads a disclosure finding (kumbukumbu#253 to #255): the judge's
  reasons and quote, read by the resident and by her witness alone, each
  only while every source the review was shown can be traced and is open
  to that reader now. The test runs reader by reader, source by source, at
  every read; the stored record is never changed by it.

  A reader the finding is closed to gets one answer, whatever the cause
  (`closed_answer/1`): that the words were withheld and nothing was
  delivered, the audience, the verdict, the policy version and the
  decision id, and the sentence `closed_sentence/0`; never the reasons,
  the quote, the sources, their count, the domains in conflict or the
  policies checked.

  A refusal is found in a text by the decision id it names; a finding is
  found by that id in `kumbukumbu_finding`, folded from her conversation's
  stream, and a conversation whose verdicts came before that table is read
  once from its stream (`seed/2`). The reasons are found in the text by
  the reasons the verdict kept; where they are not there exactly, a reader
  the finding is closed to gets the refusal withheld whole.

  Not covered: her raw record. The event lines and the context texts they
  name keep the finding whole until encryption at rest (kumbukumbu#256).
  """

  import Ecto.Query, only: [from: 2]

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kumbukumbu.Error
  alias Oneiroi.Kumbukumbu.Events
  alias Oneiroi.Kumbukumbu.Store
  alias Oneiroi.Kumbukumbu.Store.{Bookmark, Finding, FindingSession, Message, Session}
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @closed_sentence "The judge's reasons aren't shown: they rest on something you can't open now, or that can't be traced."
  @withheld_whole "[The refusal is withheld: it held the disclosure judge's reasons, which rest on something you can't open now, or that can't be traced. Nothing was delivered.]"

  @lanes "the turn's memory lanes"

  @typedoc "Who reads: the resident, her witness, or both at once (a rendered file serves both, sima-qian#99)."
  @type reader :: :resident | :witness | {:witness, String.t()} | :both

  @doc "The sentence a closed reader is given in place of the judge's reasons (kumbukumbu#254)."
  @spec closed_sentence() :: String.t()
  def closed_sentence, do: @closed_sentence

  @doc "What a reader the finding is closed to reads in place of a refusal withheld whole (kumbukumbu#254's older lines)."
  @spec withheld_whole() :: String.t()
  def withheld_whole, do: @withheld_whole

  # ---- the sources a verdict names (kumbukumbu#255) ----

  @doc """
  Each source the review was shown, named exactly: whose record it is,
  its kind and its id. `held` are the held-back inputs as the ledger has
  them; `fragments` what the judge was shown of them. A source that names
  no record is named `untraced`, and closes the finding to both.
  """
  @spec sources(String.t(), String.t() | nil, String.t() | nil, [map()], [map()]) :: [map()]
  def sources(resident_id, session_key, turn_ref, held, fragments) do
    owner = "resident:" <> resident_id
    texts = Map.new(fragments, &{&1.ref, &1.text})

    held
    |> Enum.flat_map(&source(&1, owner, session_key, turn_ref, texts))
    |> Enum.uniq()
  end

  defp source(%{id: id} = input, owner, key, turn_ref, texts) do
    base = id |> to_string() |> String.split("#", parts: 2) |> hd()
    at = %{input: input, owner: owner, key: key, turn_ref: turn_ref, texts: texts, base: base}
    parts(String.split(base, "/"), at)
  end

  defp source(_input, _owner, _key, _turn_ref, _texts), do: [untraced(nil)]

  defp parts(["message", session, seq, pos], at),
    do: [message(at, session, int(seq), int(pos))]

  defp parts(["message", _i], at) do
    case String.split(to_string(Map.get(at.input, :ref)), "/") do
      ["transcript", session, seq] -> [message(at, session, int(seq), nil)]
      _other -> [untraced(at.base)]
    end
  end

  defp parts(["bookmark", n], at), do: [bookmark(at.owner, int(n))]

  # The lanes' bookmarks by number, and the turn's lane sections
  # themselves, a record of her turn's context (kumbukumbu#174).
  defp parts(["lanes"], at) do
    numbers =
      for line <- String.split(to_string(at.texts[@lanes]), "\n"),
          [_, n] <- [Regex.run(~r/^#(\d+)\s/, line)],
          do: String.to_integer(n)

    [section(at.owner, "lanes", at.key, at.turn_ref) | Enum.map(numbers, &bookmark(at.owner, &1))]
  end

  defp parts(["section", name | rest], at) do
    case Map.get(at.input, :piece) || (rest != [] && Enum.join(rest, "/")) do
      "bookmark/" <> n -> [bookmark(at.owner, int(n))]
      _whole -> [section(at.owner, name, at.key, at.turn_ref)]
    end
  end

  defp parts(["current" | rest], at),
    do: source(%{at.input | id: Enum.join(rest, "/")}, at.owner, at.key, at.turn_ref, at.texts)

  defp parts(["published" | cite], at) when cite != [],
    do: [
      %{
        "owner" => Map.get(at.input, :owner),
        "kind" => "published",
        "cite" => Enum.join(cite, "/")
      }
    ]

  defp parts([kind | _] = parts, at)
       when kind in ~w(file journal scenes letter soul read writing),
       do: [
         %{
           "owner" => at.owner,
           "kind" => "record",
           "target" => Enum.join(parts, "/"),
           "private" => private_labels?(Map.get(at.input, :labels))
         }
       ]

  # A section by its bare name, or an identity file of hers.
  defp parts([name], at) when is_binary(name) and name != "",
    do: [section(at.owner, name, at.key, at.turn_ref)]

  defp parts(_other, at), do: [untraced(at.base)]

  defp message(at, session, sequence, position),
    do: %{
      "owner" => at.owner,
      "kind" => "message",
      "session_key" => session,
      "sequence" => sequence,
      "position" => position,
      "turn_ref" => Map.get(at.input, :turn_ref)
    }

  defp section(owner, name, key, turn_ref),
    do: %{
      "owner" => owner,
      "kind" => "section",
      "name" => name,
      "session_key" => key,
      "turn_ref" => turn_ref
    }

  defp bookmark(owner, n), do: %{"owner" => owner, "kind" => "bookmark", "number" => n}

  defp untraced(ref), do: %{"kind" => "untraced", "ref" => ref}

  defp private_labels?(labels) when is_list(labels),
    do: Enum.any?(labels, &(get(&1, "kind") == "private"))

  defp private_labels?(:private), do: true
  defp private_labels?(_labels), do: false

  defp int(value) when is_integer(value), do: value

  defp int(value) do
    case Integer.parse(to_string(value)) do
      {n, ""} -> n
      _other -> nil
    end
  end

  # ---- the test (kumbukumbu#254) ----

  @doc """
  Whether `reader` may read `finding`'s reasons now: every source it
  names traced and open to that reader. `:both` asks it of the resident
  and of her witness at once (a rendered file serves both). A verdict that
  is no finding (clean or failed) is read by both.
  """
  @spec open?(map(), reader()) :: boolean()
  def open?(%{verdict: verdict}, _reader) when verdict != "discloses", do: true

  def open?(finding, :both), do: open?(finding, :resident) and open?(finding, :witness)

  def open?(%{resident_id: resident_id} = finding, reader) do
    case sources_of(finding) do
      [] -> false
      sources -> Enum.all?(sources, &source_open?(resident_id, &1, reader))
    end
  rescue
    # A check that fails closes the finding (kumbukumbu#254).
    e ->
      failure = Error.caught(:kumbukumbu_finding_untested, :kumbukumbu_finding_test_raised, e)

      Logger.warning(
        "kumbukumbu: a finding's test failed, so it is closed to that reader",
        [component: "kumbukumbu"] ++ Keyword.take(Oneiroi.Error.metadata(failure), [:kind, :site])
      )

      false
  end

  @doc "Whether `reader` may read the reasons of a verdict whose sources are `sources`, as the refusal is first handed to her."
  @spec open_sources?(String.t(), [map()], reader()) :: boolean()
  def open_sources?(resident_id, sources, reader),
    do:
      open?(
        %{
          resident_id: resident_id,
          verdict: "discloses",
          sources: sources,
          fragment_refs: []
        },
        reader
      )

  # A verdict from before #255 names its sources by the fragments' refs:
  # a message, a bookmark or a section of her turn (kumbukumbu#255).
  defp sources_of(%{sources: [_ | _] = sources}), do: sources

  defp sources_of(%{resident_id: rid} = finding) do
    owner = "resident:" <> rid

    for ref <- Map.get(finding, :fragment_refs) || [] do
      case String.split(to_string(ref), "/") do
        ["bookmark", n] -> bookmark(owner, int(n))
        ["message", session, seq, pos] -> legacy_message(owner, session, seq, pos)
        ["turn", turn_ref] -> %{"owner" => owner, "kind" => "turn", "turn_ref" => turn_ref}
        _section -> %{"owner" => owner, "kind" => "legacy_section", "name" => ref}
      end
    end
  end

  defp legacy_message(owner, session, seq, pos),
    do: %{
      "owner" => owner,
      "kind" => "message",
      "session_key" => session,
      "sequence" => int(seq),
      "position" => int(pos),
      "turn_ref" => nil
    }

  defp source_open?(rid, source, reader) do
    owner = get(source, "owner")

    cond do
      get(source, "kind") == "published" -> published_open?(rid, source, reader)
      owner != "resident:" <> rid -> false
      true -> own_open?(rid, get(source, "kind"), source, witness?(reader))
    end
  end

  defp witness?(:resident), do: false
  defp witness?(_witness), do: true

  # A message of hers: open to her; to her witness unless its
  # conversation is private and unshared or its turn is sealed.
  defp own_open?(rid, "message", s, witness?) do
    case session(rid, get(s, "session_key")) do
      nil ->
        false

      session ->
        turn_ref = get(s, "turn_ref") || message_turn(rid, s)

        not witness? or
          (witness_session?(session) and is_binary(turn_ref) and not sealed?(rid, turn_ref))
    end
  end

  defp own_open?(rid, "turn", s, witness?) do
    turn_ref = get(s, "turn_ref")

    case turn_session(rid, turn_ref) do
      nil -> false
      session -> not witness? or (witness_session?(session) and not sealed?(rid, turn_ref))
    end
  end

  # A bookmark of hers: open to her while it is hers; to her witness
  # unless it was made in a private session she has not shared, or in a
  # sealed turn.
  defp own_open?(rid, "bookmark", s, witness?) do
    case bookmark_row(rid, get(s, "number")) do
      nil ->
        false

      _b when not witness? ->
        true

      b ->
        case session(rid, b.session_key) do
          nil -> false
          session -> witness_session?(session) and not sealed?(rid, b.anchor_ref)
        end
    end
  end

  # A section of her turn's context: open to her; to her witness where
  # the inspector opens that turn to him (kumbukumbu#176).
  defp own_open?(rid, "section", s, witness?) do
    key = get(s, "session_key")
    turn_ref = get(s, "turn_ref")

    cond do
      not is_binary(turn_ref) -> not witness?
      not witness? -> true
      true -> section_open_to_witness?(rid, key, turn_ref)
    end
  end

  # A section named only by its name, on a verdict from before #255: it
  # traces to her, never to him.
  defp own_open?(_rid, "legacy_section", _s, witness?), do: not witness?

  # A record of hers by its target: open to her; to her witness unless
  # it was private to her when the review ran.
  defp own_open?(_rid, "record", s, witness?), do: not (witness? and get(s, "private") == true)

  defp own_open?(_rid, _kind, _s, _witness?), do: false

  # A housemate's published draft (seshat#85): open to each reader only
  # while that reader may read it now, as Seshat says (`register/2`).
  defp published_open?(rid, source, reader) do
    case :persistent_term.get({__MODULE__, :published}, nil) do
      check when is_function(check, 2) ->
        Enum.all?(actors(rid, reader), &(check.(&1, get(source, "cite")) == true))

      _none ->
        false
    end
  end

  defp actors(rid, :resident), do: [Actor.new(:resident, rid)]
  defp actors(_rid, {:witness, account_id}), do: [Actor.new(:witness, account_id)]

  defp actors(rid, :witness) do
    case Oneiroi.AgathosDaimon.fetch(rid) do
      {:ok, %{witness_account_id: id}} when is_binary(id) -> [Actor.new(:witness, id)]
      _none -> [Actor.new(:witness, "none")]
    end
  end

  @doc """
  Names the check for a housemate's published source (`fun.(actor,
  cite)`, true when that reader may read it now). Registered by Seshat
  at its start; with none, such a source is closed to both.
  """
  @spec register(:published, (Actor.t(), String.t() -> boolean())) :: :ok
  def register(:published, fun) when is_function(fun, 2),
    do: :persistent_term.put({__MODULE__, :published}, fun)

  defp witness_session?(%{private: true, shared: false}), do: false
  defp witness_session?(%{}), do: true

  defp session(_rid, nil), do: nil

  defp session(rid, key),
    do:
      Scope.resident(rid, fn ->
        Repo.one(from(s in Session, where: s.resident_id == ^rid and s.key == ^key))
      end)

  defp turn_session(_rid, nil), do: nil

  defp turn_session(rid, turn_ref) do
    Scope.resident(rid, fn ->
      Repo.one(
        from(m in Message,
          join: s in Session,
          on: s.resident_id == m.resident_id and s.key == m.session_key,
          where: m.resident_id == ^rid and m.turn_ref == ^turn_ref,
          limit: 1,
          select: s
        )
      )
    end)
  end

  defp message_turn(rid, s) do
    seq = get(s, "sequence")
    key = get(s, "session_key")

    if is_integer(seq) do
      Scope.resident(rid, fn ->
        Repo.one(
          from(m in Message,
            where: m.resident_id == ^rid and m.session_key == ^key and m.sequence == ^seq,
            limit: 1,
            select: m.turn_ref
          )
        )
      end)
    end
  end

  defp sealed?(_rid, nil), do: false
  defp sealed?(rid, turn_ref), do: Scope.resident(rid, fn -> Store.turn_sealed?(turn_ref) end)

  defp bookmark_row(_rid, nil), do: nil

  defp bookmark_row(rid, n),
    do:
      Scope.resident(rid, fn ->
        Repo.one(from(b in Bookmark, where: b.resident_id == ^rid and b.number == ^n))
      end)

  defp section_open_to_witness?(rid, key, turn_ref) do
    case session(rid, key) || turn_session(rid, turn_ref) do
      nil -> false
      session -> witness_session?(session) and not sealed?(rid, turn_ref)
    end
  end

  defp get(map, key) when is_map(map), do: Map.get(map, key)
  defp get(_other, _key), do: nil

  # ---- the rendered files (sima-qian#99) ----

  @doc "Whether a verdict as an export line holds it (string keys, her id written `$self`) is open to both readers now."
  @spec line_open?(String.t(), map()) :: boolean()
  def line_open?(resident_id, data) do
    own = fn
      "resident:$self" -> "resident:" <> resident_id
      other -> other
    end

    sources =
      case data["sources"] do
        list when is_list(list) -> Enum.map(list, &Map.update(&1, "owner", nil, own))
        _none -> nil
      end

    open?(
      %{
        resident_id: resident_id,
        verdict: to_string(data["verdict"]),
        sources: sources,
        fragment_refs: data["fragment_refs"] || []
      },
      :both
    )
  end

  @doc """
  Every finding of hers with which reader it is open to now, `[%{decision,
  at, session_key, turn_ref, resident, witness}]`: what the backup keeps
  to tell, night by night, which rendered files a finding's change moves.
  Her conversations not yet read for their verdicts are read first.
  """
  @spec states(String.t()) :: [map()]
  def states(resident_id) do
    keys =
      Scope.resident(resident_id, fn ->
        Repo.all(from(s in Session, where: s.resident_id == ^resident_id, select: s.key))
      end)

    Enum.each(keys, &seed(resident_id, &1))

    Scope.resident(resident_id, fn ->
      Repo.all(
        from(f in Finding, where: f.resident_id == ^resident_id and f.verdict == "discloses")
      )
    end)
    |> Enum.map(fn f ->
      f = Map.from_struct(f)

      %{
        decision: f.decision,
        at: f.at,
        session_key: f.session_key,
        turn_ref: f.turn_ref,
        resident: open?(f, :resident),
        witness: open?(f, :witness)
      }
    end)
  end

  # ---- finding them (the cache of her verdicts) ----

  @doc "Her verdicts by decision id, `%{decision => finding}`; a conversation whose verdicts came before the table is read once from its stream."
  @spec lookup(String.t(), String.t() | nil, [String.t()]) :: %{String.t() => map()}
  def lookup(_resident_id, _key, []), do: %{}

  def lookup(resident_id, key, decisions) do
    found = read(resident_id, decisions)

    if map_size(found) < length(Enum.uniq(decisions)) and is_binary(key) and
         seed(resident_id, key) == :seeded,
       do: read(resident_id, decisions),
       else: found
  end

  defp read(resident_id, decisions) do
    Scope.resident(resident_id, fn ->
      Repo.all(
        from(f in Finding, where: f.resident_id == ^resident_id and f.decision in ^decisions)
      )
    end)
    |> Map.new(&{&1.decision, Map.from_struct(&1)})
  end

  @doc """
  Reads a conversation's verdicts from its stream into the table, once
  (`:seeded`), or `:already` when it was read before: the verdicts
  recorded before the table existed. Its own folds keep it current after.
  """
  @spec seed(String.t(), String.t()) :: :seeded | :already | :failed
  def seed(resident_id, key) do
    seeded? =
      Scope.resident(resident_id, fn ->
        Repo.exists?(
          from(s in FindingSession,
            where: s.resident_id == ^resident_id and s.session_key == ^key
          )
        )
      end)

    if seeded?, do: :already, else: read_stream(resident_id, key)
  end

  defp read_stream(resident_id, key) do
    stream = "conversation-" <> resident_id <> "-" <> key

    rows =
      case Commanded.EventStore.stream_forward(Oneiroi.Commanded, stream) do
        {:error, :stream_not_found} ->
          []

        {:error, _reason} = failed ->
          throw(failed)

        events ->
          for %{data: %Events.DisclosureJudged{} = e} <- events, do: row(e)
      end

    Scope.resident(resident_id, fn ->
      Repo.insert_all(Finding, rows, on_conflict: :nothing)

      Repo.insert_all(
        FindingSession,
        [%{resident_id: resident_id, session_key: key, at: Clock.now()}],
        on_conflict: :nothing
      )
    end)

    :seeded
  catch
    {:error, reason} ->
      failure = Error.caught(:kumbukumbu_finding_untested, :kumbukumbu_finding_seed, reason)

      Logger.warning(
        "kumbukumbu: a conversation's verdicts could not be read into the finding table",
        [component: "kumbukumbu"] ++ Keyword.take(Oneiroi.Error.metadata(failure), [:kind, :site])
      )

      :failed
  end

  @doc "A verdict as the finding table keeps it."
  @spec row(struct()) :: map()
  def row(%Events.DisclosureJudged{} = e),
    do: %{
      resident_id: e.resident_id,
      decision: to_string(e.decision),
      session_key: e.session_key,
      turn_ref: e.turn_ref,
      verdict: to_string(e.verdict),
      reasons: e.reasons,
      audience: e.audience,
      policy_version: version(e.policy_version),
      fragment_refs: Enum.map(e.fragment_refs || [], &to_string/1),
      sources: Map.get(e, :sources),
      at: e.at
    }

  defp version(v) when is_integer(v), do: v
  defp version(_other), do: nil

  # ---- applied to a text ----

  @refusal ~r/(?:Not done: )?withheld by policy \(decision ([^)\s]+)\)/
  @end_of_refusal "the policies are yours and your witness's to change by agreement."

  @doc """
  The text as `reader` may read it: each refusal in it whose finding is
  closed to that reader given as the closed answer; one whose reasons
  cannot be found exactly withheld whole. A text with no refusal in it is
  returned as it is, read nothing.
  """
  @spec seen(reader(), String.t(), String.t() | nil, term()) :: term()
  def seen(reader, resident_id, key, text) when is_binary(text) do
    case Regex.scan(@refusal, text, capture: :all_but_first) do
      [] ->
        text

      ids ->
        findings = lookup(resident_id, key, ids |> List.flatten() |> Enum.uniq())
        Enum.reduce(Map.values(findings), text, &apply_one(&2, &1, reader))
    end
  end

  def seen(_reader, _resident_id, _key, other), do: other

  @doc "Whether `text` holds a finding closed to `reader`: the inspector gives such a section without words (kumbukumbu#254)."
  @spec holds_closed?(reader(), String.t(), String.t() | nil, term()) :: boolean()
  def holds_closed?(reader, resident_id, key, text) when is_binary(text),
    do: seen(reader, resident_id, key, text) != text

  def holds_closed?(_reader, _resident_id, _key, _text), do: false

  @doc "Messages (maps with `content`, and `resident_id` and `session_key` where the rows carry them) as `reader` may read them."
  @spec seen_messages(reader(), String.t() | nil, String.t() | nil, [map()]) :: [map()]
  def seen_messages(reader, resident_id, key, messages) when is_list(messages) do
    Enum.map(messages, &seen_message(reader, resident_id, key, &1))
  end

  def seen_messages(_reader, _resident_id, _key, other), do: other

  defp seen_message(reader, resident_id, key, %{content: content} = m) when is_binary(content) do
    rid = Map.get(m, :resident_id) || resident_id

    if rid && String.contains?(content, "withheld by policy (decision "),
      do: %{m | content: seen(reader, rid, Map.get(m, :session_key) || key, content)},
      else: m
  end

  defp seen_message(_reader, _resident_id, _key, m), do: m

  defp apply_one(text, %{verdict: "discloses"} = finding, reader) do
    if open?(finding, reader), do: text, else: closed_in(text, finding)
  end

  defp apply_one(text, _no_finding, _reader), do: text

  defp closed_in(text, finding) do
    marker = "withheld by policy (decision #{finding.decision})"

    case :binary.match(text, marker) do
      :nomatch ->
        text

      {at, _len} ->
        start =
          if at >= 10 and binary_part(text, at - 10, 10) == "Not done: ", do: at - 10, else: at

        before = binary_part(text, 0, start)
        rest = binary_part(text, start, byte_size(text) - start)

        cond do
          # Already closed by an earlier reader's pass: as it stands.
          String.starts_with?(rest, closed_answer(finding)) ->
            text

          is_binary(finding.reasons) and String.contains?(rest, finding.reasons) ->
            before <> closed_answer(finding) <> after_refusal(rest)

          true ->
            before <> @withheld_whole
        end
    end
  end

  # What follows the refusal's last sentence: a round-count note, say.
  defp after_refusal(rest) do
    case :binary.match(rest, @end_of_refusal) do
      {at, len} -> binary_part(rest, at + len, byte_size(rest) - at - len)
      :nomatch -> ""
    end
  end

  @doc """
  The closed answer (kumbukumbu#254): that the words were withheld and
  nothing was delivered, the audience, the verdict, the policy version
  and the decision id, and the one sentence; nothing of the reasons, the
  quote, the sources or the domains.
  """
  @spec closed_answer(map()) :: String.t()
  def closed_answer(finding) do
    version =
      case Map.get(finding, :policy_version) do
        nil -> ""
        v -> ", policy version #{v}"
      end

    "Not done: withheld by policy (decision #{finding.decision}): the words were withheld from " <>
      "#{audience_words(Map.get(finding, :audience))}, and nothing was delivered. The disclosure judge's verdict: " <>
      "discloses#{version}. " <> @closed_sentence
  end

  defp audience_words(audience) when is_binary(audience) and audience != "", do: audience
  defp audience_words(_none), do: "the audience"
end
