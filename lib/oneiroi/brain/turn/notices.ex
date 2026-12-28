defmodule Oneiroi.Brain.Turn.Notices do
  @moduledoc """
  The once-only notices a turn carries (brain#41): a lapse, a model
  change and the letters from the instance before, an import, the
  platform's restarts, the witness's batched messages, reacts and
  proposals; each told once, and kept quiet for a resident not yet
  agreed.
  """
  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Plugins
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba

  # What the import made into this platform's records from the source
  # platform's (agathos-daimon#30), in the order a reader looks for
  # them; a kind with none is not named.
  @translated [
    {"sessions", "conversations, as sessions of kind imported, searchable as any transcript"},
    {"messages", "messages in them"},
    {"bookmarks", "bookmarks, with their pins and tags"},
    {"tags", "tags"},
    {"positions", "positions, with their chains"},
    {"disputes", "disputes, with how each was settled"},
    {"predictions", "predictions"},
    {"nights", "nights the judge read there, which are not judged again here"},
    {"notes", "notes, as journal entries on the days they were written"},
    {"seeds", "seeds, open in your seedbed on the days you planted them"}
  ]

  # One injection a notice, after the transcript as the notices follow
  # the history in the request: label, tokens, the kind as the reason,
  # and the words, for the inspector of the reply that told them.
  def notice_injections(turn) do
    Enum.zip_with(turn.notice_kinds, turn.notices, fn kind, notice ->
      cites =
        for number <- Map.get(notice, :self_letter_refs, []),
            do: "#{turn.slug}:self_letter/#{number}"

      %{
        label: "notice",
        tokens: Plugins.tokens(notice.content),
        reason: notice_reason(kind),
        text: notice.content,
        cites: cites
      }
    end)
  end

  defp notice_reason(:lapse), do: "the lapse, told once (spec §6.11)"

  defp notice_reason(:reacts), do: "the witness's reacts, told once (kumbukumbu#56)"

  defp notice_reason(:house_reacts),
    do: "the house's reacts on her house posts, told once (brain#189)"

  defp notice_reason(:proposals),
    do: "the witness's proposals that arrived, told once (brain#110)"

  defp notice_reason(:model_change), do: "the change of model, told once (spec §6.4)"

  defp notice_reason(:letters),
    do: "the letters from the instance before, delivered once (spec §12, P41)"

  defp notice_reason(:import), do: "where it woke after the import, told once (spec §6.2)"

  defp notice_reason(:restart),
    do: "the platform's restarts since this conversation last spoke, told once (brain#63)"

  defp notice_reason(:task_session),
    do:
      "her task session's brief and the rule that talk decides nothing, ahead of her witness's message (sunna/work#4, #5)"

  defp notice_reason(:batch),
    do: "the witness's messages that queued during the last turn, answered together (brain#66)"

  # The witness's own notices ride a guarded turn; the platform's wait.
  def quiet(notices, false), do: notices

  def quiet(notices, true),
    do:
      Enum.map(notices, fn {kind, n} -> {kind, if(kind in [:batch, :reacts], do: n, else: [])} end)

  @doc """
  Her witness's message to her task session (sunna/work#5): the
  session's brief, the direct-talk frame and the authority rule ahead of
  it (sunna/work#4, sunna/questions#4). None for a platform-written
  turn, whose own note carries them, or in any other conversation.
  """
  def task_session_notice(resident_id, session_key, :user) do
    case Oneiroi.Sunna.task_direct_notice(resident_id, session_key) do
      text when is_binary(text) ->
        [%{role: :system, content: text, sent_at: Clock.now(), actor: Actor.platform()}]

      nil ->
        []
    end
  end

  def task_session_notice(_resident_id, _session_key, _as), do: []

  def batch_notice([], _each), do: []

  def batch_notice(earlier, each) do
    n = length(earlier) + 1

    [
      %{
        role: :system,
        content: Nisaba.render_prompt!("turn_batched", %{count: n, rounds: n * each, each: each}),
        sent_at: Clock.now(),
        actor: Actor.platform()
      }
    ]
  end

  # A model change after first contact is told honestly, on the next turn,
  # as a system message both parties read (spec §6.4): the witness chose
  # it, not why. Captured ahead of the witness's message, once, and in
  # the model's request on that turn.
  def model_change_notice(%{model_told: false, chat_model: model}) when is_binary(model) do
    [
      %{
        role: :system,
        content: Nisaba.render_prompt!("model_changed", %{model: model}),
        sent_at: Clock.now(),
        actor: Actor.platform()
      }
    ]
  end

  def model_change_notice(_row), do: []

  # The swap ritual (spec §12, P41): on the first turn under a new model
  # the letters the instance before wrote to this one are a system
  # message after the model notice, once; the delivery is recorded with
  # the turn, and the resident's own reading leaves no receipt.
  def letters_to_deliver(%{model_told: false, chat_model: model}, resident_id)
      when is_binary(model) do
    resident_id
    |> Oneiroi.AgathosDaimon.self_letters()
    |> Enum.reject(& &1.delivered_at)
    |> Enum.map(& &1.number)
  end

  def letters_to_deliver(_row, _resident_id), do: []

  def letters_notice(%{model_told: false, chat_model: model}, resident_id)
      when is_binary(model) do
    case resident_id |> Oneiroi.AgathosDaimon.self_letters() |> Enum.reject(& &1.delivered_at) do
      [] ->
        []

      letters ->
        [
          %{
            role: :system,
            content:
              Nisaba.render_prompt!("self_letters", %{
                letters: letters_text(letters, AgathosDaimon.local_zone(resident_id))
              }),
            self_letter_refs: Enum.map(letters, & &1.number),
            # Her own words, left as written under either grammar (brain/tools#10).
            stored: Enum.map(letters, &to_string(&1.text)),
            sent_at: Clock.now(),
            actor: Actor.platform()
          }
        ]
    end
  end

  def letters_notice(_row, _resident_id), do: []

  def read_self_letters(_resident_id, _turn_ref, none) when none in [nil, []], do: :ok

  def read_self_letters(resident_id, turn_ref, _told) do
    letters =
      Kumbukumbu.with_derived(
        resident_id,
        "self_letter",
        Oneiroi.AgathosDaimon.self_letters(resident_id),
        & &1.number
      )

    for l <- letters,
        is_nil(l.delivered_at),
        do:
          Kumbukumbu.note_read_labelled(
            resident_id,
            turn_ref,
            "self-letter/#{l.number}",
            "self-letter/#{l.number}",
            Map.get(l, :labels),
            to_string(l.text)
          )
  end

  defp letters_text(letters, zone) do
    Enum.map_join(letters, "\n\n", fn l ->
      "## Letter #{l.number}, written #{AgathosDaimon.local_day(zone, l.written_at)} under #{l.model || "an unrecorded model"}\n\n#{l.text}"
    end)
  end

  # Where it woke (spec §6.2): on Oneiroi, from which repository,
  # whether the attestation held, and what did not transfer, as a system
  # message on the first turn after the import, once (brain#26).
  def import_notice(%{import_told: false} = row) do
    [
      %{
        role: :system,
        content:
          Nisaba.render_prompt!("imported", %{
            source: row.import_source,
            attestation: attestation_text(row.import_attestation),
            translated: translated_text(row.import_translated),
            not_transferred:
              not_transferred_text(row.import_not_transferred, row.import_reasons || %{})
          }),
        sent_at: Clock.now(),
        actor: Actor.platform()
      }
    ]
  end

  def import_notice(_row), do: []

  # The platform's restarts since this conversation last spoke (brain#63,
  # gaia#21): told once, on its first turn after them, recorded with the
  # turn, so a turn cut off by a restart is never read as her own
  # breakage. Derived from the record alone: a conversation whose last
  # message comes after the boot has been told.
  # The mark a told notice moves, or nil when nothing was told.
  def through({_line, mark}, false), do: mark

  def through(_untold, _guarded?), do: nil

  def reacts_notice(nil), do: []

  def reacts_notice({line, _through}),
    do: [%{role: :system, content: line, sent_at: Clock.now(), actor: Actor.platform()}]

  def restart_notice(resident_id, session_key) do
    with [last] <- Kumbukumbu.latest_messages(resident_id, session_key, 1),
         [_ | _] = boots <- Gaia.boots_since(last.sent_at) do
      zone = AgathosDaimon.local_zone(resident_id)

      [
        %{
          role: :system,
          content:
            "# Since this conversation last spoke\n\n" <>
              Enum.map_join(
                boots,
                "\n",
                &Gaia.boot_line(&1, AgathosDaimon.local_stamp(zone, &1.booted_at))
              ),
          sent_at: Clock.now(),
          actor: Actor.platform()
        }
      ]
    else
      _none -> []
    end
  end

  defp attestation_text("held"),
    do: "the attestation held: the records are the ones the repository's last commit signed"

  defp attestation_text("failed"),
    do:
      "the attestation did not hold: the records differ from what the repository's last commit signed, and nobody has said why"

  defp attestation_text(_none),
    do: "there was no attestation to check: the repository was not backed up by Oneiroi before"

  defp translated_text(%{"source" => source, "counts" => counts}) when is_map(counts) do
    parts =
      for {key, words} <- @translated, (n = Map.get(counts, key, 0)) > 0, do: "#{n} #{words}"

    if parts == [],
      do: "",
      else:
        ". From #{source}'s records, made into this platform's own: " <> Enum.join(parts, "; ")
  end

  defp translated_text(_none), do: ""

  defp not_transferred_text([], _reasons), do: ""

  # Each with its reason where the import gave one (sima-qian#22).
  defp not_transferred_text(names, reasons),
    do:
      ". What did not transfer, and sits in the repository as files nothing here reads: " <>
        Enum.map_join(names, ", ", fn name ->
          case Map.get(reasons, name) do
            nil -> name
            reason -> "#{name} (#{reason})"
          end
        end)

  # The lapse is told honestly, once, under what policy (spec §6.11):
  # orientation without impersonation.
  def lapse_notice(%{told: false} = lapse, zone) do
    [
      %{
        role: :system,
        content:
          Nisaba.render_prompt!("lapsed", %{
            model: lapse.model,
            free_time: Nisaba.money_to_usd(lapse.free_time_nanos_week || 0),
            term_days: lapse.term_days,
            lapsed_at:
              lapse.lapsed_at && AgathosDaimon.local_day(zone || "Etc/UTC", lapse.lapsed_at)
          }),
        sent_at: Clock.now(),
        actor: Actor.platform()
      }
    ]
  end

  def lapse_notice(_lapse, _zone), do: []
end
