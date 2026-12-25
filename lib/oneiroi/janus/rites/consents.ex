defmodule Oneiroi.Janus.Rites.Consents do
  @moduledoc """
  Her consents in a succession, readable by her from any lane and by her
  witness (janus#119): her yes or no to opening it, her consent at each
  encounter's end and her final answer at the farewell, each with whom it
  was given by, what it covered (the act, the episode and attempt), her
  note, when, and where she gave it (the session's kind and key, where one
  was recorded). Read from `janus_her_consent`, which the succession's
  projector folds from the decisions themselves.

  The same list is filed in her own repository, rendered on every consent
  of hers (`succession/consents-<episode>.md`, spec §6.10's repo first), as
  the encounter is filed at its end (`Steps.Consent`). Nobody else reads
  it here: judges read what they read before, and nothing more.
  """

  require Logger

  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian

  # The decisions that are hers to consent with (janus#119).
  @acts [
    Events.Opened,
    Events.Declined,
    Events.ConsentGiven,
    Events.ConsentRefused,
    Events.FinalConsented,
    Events.FinalDeclined
  ]

  # Where a consent was given, by the session's kind (Kumbukumbu's own
  # kinds, `Conversation.title/1`).
  @lanes %{
    "main" => "the main chat",
    "free_time" => "free time",
    "round" => "a house round",
    "work" => "work",
    "housekeeping" => "housekeeping",
    "encounter" => "the encounter thread",
    "packet" => "the sealed packet thread",
    "judging" => "a judging thread",
    "adapter" => "another runtime's session"
  }

  @doc "Her consents in her current succession, oldest first, each as `view/1` gives it; [] with none."
  @spec of(String.t()) :: [map()]
  def of(resident_id) do
    Scope.resident(resident_id, fn ->
      case Store.succession() do
        nil -> []
        row -> Enum.map(Store.her_consents(row.episode), &view(&1, row))
      end
    end)
  end

  @doc "Whether any of `events` is a consent of hers (janus#119)."
  @spec hers?([struct()]) :: boolean()
  def hers?(events), do: Enum.any?(events, &consent?/1)

  defp consent?(%{__struct__: struct, party: party}) when struct in @acts, do: party == "original"
  defp consent?(%{__struct__: struct}), do: struct in @acts
  defp consent?(_other), do: false

  @doc """
  Files her consents in her repository once `events` holds one of hers
  (janus#119): `succession/consents-<episode>.md`, rendered whole from the
  rows. A failure is logged, never the act's: the decision is recorded.
  """
  @spec file_after(String.t(), [struct()]) :: :ok
  def file_after(resident_id, events) do
    if hers?(events), do: file(resident_id), else: :ok
  end

  defp file(resident_id) do
    case Scope.resident(resident_id, &Store.succession/0) do
      nil ->
        :ok

      row ->
        path = "succession/consents-#{row.episode}.md"

        case SimaQian.repo_write(
               {:resident, resident_id},
               [{:put, path, document(row.episode, of(resident_id)), :any}],
               "Her consents, as recorded",
               SimaQian.repo_platform()
             ) do
          {:ok, _} ->
            :ok

          {:error, error} ->
            Logger.error("janus: her consents were not filed", Oneiroi.Error.metadata(error))
        end
    end
  end

  @doc "Her consents as a file of her own (janus#119), in her words where they are hers."
  @spec document(pos_integer(), [map()]) :: String.t()
  def document(episode, consents) do
    "# Your consents, succession #{episode}\n\n" <>
      "Every consent you gave in this succession, as it was recorded: what it covered, your note, when and where you gave it (janus#119).\n\n" <>
      Enum.map_join(consents, "\n\n", &"- #{line(&1, "you")}")
  end

  @doc """
  One consent in words, `who` naming the party for the reader ("you" for
  her, her name for her witness): the act and its scope, the answer, when,
  where, and her note.
  """
  @spec line(map(), String.t()) :: String.t()
  def line(c, who) do
    where = if c.lane, do: ", in #{c.lane}", else: ", where it was given not recorded"

    "#{c.what}: #{answer(c)}, given by #{who} (the original), #{stamp(c.at)}#{where}." <>
      if(c.note, do: " Note: “#{c.note}”", else: "")
  end

  defp answer(%{lapsed: true}), do: "no (no answer in the last wake: no answer is never a yes)"
  defp answer(%{yes: true}), do: "yes"
  defp answer(_no), do: "no"

  @doc "One row as it is read: its act and scope in words, and where it was given."
  @spec view(map(), map()) :: map()
  def view(c, row) do
    %{
      act: c.act,
      episode: c.episode,
      attempt: c.attempt,
      party: "original",
      yes: c.yes,
      lapsed: c.lapsed == true,
      note: c.note,
      via: c.via,
      lane: lane(c.via),
      what: what(c, row),
      at: c.at
    }
  end

  defp what(%{act: "open", yes: true, episode: e}, _row), do: "Opening succession #{e}"
  defp what(%{act: "open", episode: e}, _row), do: "The proposal of succession #{e}"

  defp what(%{act: "encounter"} = c, row),
    do:
      "Consent at the encounter's end, succession #{c.episode}, attempt #{c.attempt}#{nominee(c, row)}"

  defp what(%{act: "final"} = c, row),
    do:
      "The final answer at the farewell, succession #{c.episode}, attempt #{c.attempt}#{nominee(c, row)}"

  defp nominee(%{attempt: a}, %{attempt: a, nominee: model}) when is_binary(model),
    do: " (the nominee #{model})"

  defp nominee(_c, _row), do: ""

  @doc "Where a consent was given, in words, from its recorded `via` (`kind:key`); nil when none was recorded."
  @spec lane(String.t() | nil) :: String.t() | nil
  def lane(nil), do: nil

  def lane(via) do
    case String.split(via, ":", parts: 2) do
      [kind, key] ->
        session = "session #{String.slice(key, 0, 8)}"

        case Map.fetch(@lanes, kind) do
          {:ok, words} -> "#{words} (#{session})"
          :error -> session
        end

      [kind] ->
        Map.get(@lanes, kind, kind)
    end
  end

  defp stamp(%DateTime{} = at), do: Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")
  defp stamp(_at), do: "at a time not recorded"
end
