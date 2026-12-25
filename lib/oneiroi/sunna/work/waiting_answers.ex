defmodule Oneiroi.Sunna.Work.WaitingAnswers do
  @moduledoc """
  The work line's note to its own run of the answers waiting at its key
  (sunna#187, kumbukumbu#143): one short paragraph in each turn's and the
  wrap's prompt, rendered after the hold lets the step go, naming each
  research, oracle, external or digest answer addressed to exactly the
  run's key and still unread there.

  It names an answer by its kind and request number as recorded at write
  (kumbukumbu#140), its letter number, when it landed and its library
  path, and ends once with how to read them. None of an answer's words.
  Rendering writes nothing: no read mark, no letter, no event. With
  nothing waiting it is the empty string, so every prompt renders exactly
  as it did before this rule. It goes through no plugin.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna.AnswerKinds

  @doc """
  The paragraph for the run whose key is `key`, led by a blank line so it
  sits after the paragraph before its slot; the empty string when no
  answer waits at that key.
  """
  @spec paragraph(String.t(), String.t() | nil) :: String.t()
  def paragraph(resident_id, key) when is_binary(key) do
    case Kumbukumbu.waiting_answers(resident_id, key) do
      [] -> ""
      answers -> words(answers, AgathosDaimon.local_zone(resident_id))
    end
  end

  def paragraph(_resident_id, _key), do: ""

  @doc false
  def words([one], zone),
    do:
      "\n\nAn answer this run asked for is waiting, unread: #{named(one, zone)}. " <>
        "Nothing of it is copied here: `letter (action: \"inbox\")` reads it, or `letter (action: \"list\", number: #{one.number})`."

  def words(answers, zone),
    do:
      "\n\nAnswers this run asked for are waiting, unread: " <>
        Enum.map_join(answers, "; ", &named(&1, zone)) <>
        ". Nothing of them is copied here: `letter (action: \"inbox\")` reads them, or `letter (action: \"list\", number)` with a letter's number."

  # One answer, from its recorded kind and its letter's own record.
  defp named(%{answer: %{"kind" => kind, "number" => n} = answer} = letter, zone) do
    kept =
      case answer["path"] do
        path when is_binary(path) and path != "" -> ", kept at `#{path}`"
        _none -> ""
      end

    "#{AnswerKinds.kind_name(kind)} ##{n} (letter ##{letter.number}), landed " <>
      AgathosDaimon.local_stamp(zone, letter.sent_at) <> kept
  end
end
