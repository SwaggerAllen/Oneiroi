defmodule Oneiroi.Seshat.Citations.RecordRender do
  @moduledoc """
  A record's fixed rendering for a copy taken by reference (seshat#178):
  what a copy's bytes are, decided once for each record kind that may be
  a `from` source, by a versioned renderer, and the SHA-256 of those
  bytes, which stands in for a pin.

  A rendering shows what the kind's read shows of that one record, the
  same fields in the same order, without the read's frame: no page
  header, no place in the conversation, no time in her zone, no
  neighbouring message, no cut marker and no annotation. Only stored
  fields that stand as written, so the same record rendered by the same
  version gives the same bytes whenever it runs.

  A renderer is never changed in place: a change is a new version beside
  it, and every version a recorded copy names stays runnable here
  (`render/2` keeps a clause for each).
  """

  @letter "letter/1"
  @turn "transcript-turn/1"
  @versions [@letter, @turn]

  @doc "The renderer version a kind copies by now, or nil when the kind has none."
  @spec current(String.t()) :: String.t() | nil
  def current("letter"), do: @letter
  def current("transcript"), do: @turn
  def current(_kind), do: nil

  @doc "Whether a recorded version still runs."
  @spec runs?(String.t()) :: boolean()
  def runs?(version), do: version in @versions

  @doc """
  The bytes of one record by a renderer version: a letter (`letter/1`,
  the stored letter) or a transcript turn (`transcript-turn/1`, its
  stored messages in capture order).
  """
  @spec render(String.t(), map() | [map()]) :: String.t()
  def render(@letter, letter) do
    head =
      "##{letter.number} from #{letter.from_name}, to #{letter.to_name}, #{utc(letter.sent_at)}" <>
        reply(letter.in_reply_to) <> copy(Map.get(letter, :link))

    head <> ":\n" <> to_string(letter.text)
  end

  def render(@turn, messages) when is_list(messages),
    do: Enum.map_join(messages, "\n\n", &message/1)

  # Each message as captured: its turn, role, speaker and time sent in
  # UTC, then its words whole (a tool call and its result are messages
  # of the turn too).
  defp message(m) do
    when_sent = if Map.get(m, :instant_inferred), do: "time unknown", else: utc(m.sent_at)

    "[#{m.turn_ref}] #{m.role}, #{speaker(m)}, #{when_sent}:\n" <> to_string(m.content)
  end

  defp speaker(%{actor_kind: kind}) when is_binary(kind) and kind != "", do: kind
  defp speaker(%{role: role}), do: to_string(role)

  defp reply(nil), do: ""
  defp reply(n), do: ", in reply to ##{n}"

  defp copy(%{"direction" => "from", "resident" => who, "number" => theirs}),
    do: ", the copy of #{who}'s ##{theirs}"

  defp copy(%{"direction" => "to", "resident" => who}), do: ", a copy is #{who}'s"
  defp copy(_none), do: ""

  defp utc(%DateTime{} = at), do: at |> DateTime.truncate(:second) |> DateTime.to_iso8601()
  defp utc(_unknown), do: "time unknown"

  @doc "The digest a copy records (seshat#178): `sha256:` and the lowercase hex of its bytes."
  @spec digest(String.t()) :: String.t()
  def digest(bytes) when is_binary(bytes),
    do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)

  @doc "A digest as an answer shows it: `sha256:` and its first 12 characters."
  @spec short(String.t()) :: String.t()
  def short("sha256:" <> hex), do: "sha256:" <> String.slice(hex, 0, 12)
  def short(other), do: other
end
