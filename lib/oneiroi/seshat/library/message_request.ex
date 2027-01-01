defmodule Oneiroi.Seshat.Library.MessageRequest do
  @moduledoc "The ordered checks for one message (seshat/library#25, seshat/library#33)."
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Library.MessageTime

  @folder "human-correspondence"
  @namespace Ecto.UUID.dump!("ef65ed42-0993-43ac-b69e-5273d437eef1")

  def check(id, attrs, actor) do
    text = attrs["text"] |> string() |> String.replace("\r\n", "\n") |> String.trim()
    from = line(attrs["from"])
    link = string(attrs["link"]) |> String.trim()

    with :ok <- required(id, actor, text, from),
         {:ok, written} <- written(attrs["written_at"]),
         :ok <- link(attrs["link"], link),
         {:ok, uuid} <- submission(id, attrs["submission"]),
         {:ok, target} <- target(id, attrs),
         :ok <- confirmation(Map.get(attrs, "confirm_duplicate", false)) do
      {:ok, target,
       %{
         id: uuid,
         from: from,
         text: text,
         link: link,
         written: written,
         confirm: attrs["confirm_duplicate"] == true
       }}
    end
  end

  defp required(id, actor, text, from) do
    cond do
      is_nil(Kinds.named(id, @folder)) ->
        {:error, Error.new(:seshat_paste_no_kind, :seshat_pastes_no_kind, kind: @folder)}

      actor.kind != :witness ->
        invalid(
          Error.new(:seshat_paste_invalid, :seshat_pastes_witness_only),
          "only the witness adds a message"
        )

      text == "" ->
        invalid(
          Error.new(:seshat_paste_invalid, :seshat_pastes_no_text),
          "a message needs its words"
        )

      from == "" ->
        invalid(
          Error.new(:seshat_paste_invalid, :seshat_pastes_no_from),
          "a paste is one message now: say who wrote it"
        )

      String.length(from) > 200 ->
        invalid(
          Error.new(:seshat_paste_invalid, :seshat_pastes_from_long),
          "who wrote it, in one line of up to 200"
        )

      true ->
        :ok
    end
  end

  defp written(value) when value in [nil, ""],
    do:
      invalid(
        Error.new(:seshat_paste_invalid, :seshat_pastes_no_written),
        "say when the message was written"
      )

  defp written(value) do
    case MessageTime.normalize(value) do
      :invalid ->
        invalid(
          Error.new(:seshat_paste_invalid, :seshat_pastes_written_bad),
          "a written time is a date and time with its offset, like 2026-12-14T09:05-08:00"
        )

      {:ok, time} ->
        if MessageTime.instant(time) > DateTime.to_unix(Clock.now()) + 300,
          do:
            invalid(
              Error.new(:seshat_paste_invalid, :seshat_pastes_written_future),
              "a message can't be written in the future"
            ),
          else: {:ok, time}
    end
  end

  defp link(raw, "") when is_nil(raw) or is_binary(raw), do: :ok

  defp link(_, url) do
    with true <- String.length(url) <= 2000 and not Regex.match?(~r/\s/u, url),
         {:ok, %URI{scheme: scheme, host: host}}
         when scheme in ["http", "https"] and host not in [nil, ""] <- URI.new(url) do
      :ok
    else
      _ ->
        invalid(
          Error.new(:seshat_paste_invalid, :seshat_pastes_link_bad),
          "a link is one http(s) address of up to 2,000 characters"
        )
    end
  end

  # RFC 9562 UUIDv5. The namespace is fixed and both input UUIDs are
  # fixed width, so the name has just one decomposition.
  defp submission(id, value) when is_binary(value) and byte_size(value) == 36 do
    case Ecto.UUID.cast(value) do
      {:ok, uuid} ->
        <<a::48, _::4, b::12, _::2, c::62, _::binary>> =
          :crypto.hash(:sha, [@namespace, id, uuid])

        {:ok, Ecto.UUID.load!(<<a::48, 5::4, b::12, 2::2, c::62>>)}

      :error ->
        bad_submission()
    end
  end

  defp submission(_, _), do: bad_submission()

  defp bad_submission,
    do:
      invalid(
        Error.new(:seshat_paste_invalid, :seshat_pastes_submission_bad),
        "an add carries its submission id, a UUID"
      )

  defp target(id, %{"path" => path}) when path not in [nil, ""] do
    if is_binary(path) and String.starts_with?(path, @folder <> "/") do
      with {:ok, path} <- Kinds.normalize(id, path), do: {:ok, %{path: path, preamble: nil}}
    else
      invalid(
        Error.new(:seshat_paste_invalid, :seshat_pastes_outside_folder),
        "choose a conversation under human-correspondence/"
      )
    end
  end

  defp target(_, attrs) do
    who = line(attrs["with"])
    title = line(attrs["title"])

    cond do
      who == "" ->
        invalid(
          Error.new(:seshat_paste_invalid, :seshat_pastes_no_one),
          "say whom the conversation is with"
        )

      String.length(who) > 200 ->
        invalid(
          Error.new(:seshat_paste_invalid, :seshat_pastes_with_long),
          "whom it is with, in one line of up to 200"
        )

      String.length(title) > 200 ->
        invalid(
          Error.new(:seshat_paste_invalid, :seshat_pastes_title_long),
          "a title is one line of up to 200"
        )

      true ->
        conversation(who, if(title == "", do: "Conversation with #{who}", else: title))
    end
  end

  defp conversation(who, title) do
    slug =
      title
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/u, "-")
      |> String.trim("-")
      |> String.slice(0, 80)
      |> String.trim("-")

    if slug == "",
      do:
        invalid(
          Error.new(:seshat_paste_invalid, :seshat_pastes_no_name),
          "give the title a letter or digit"
        ),
      else: {:ok, %{path: "#{@folder}/#{slug}.md", preamble: "# #{title}\n\nWith #{who}.\n"}}
  end

  defp confirmation(value) when is_boolean(value), do: :ok

  defp confirmation(_),
    do:
      invalid(
        Error.new(:seshat_paste_invalid, :seshat_pastes_confirmation_bad),
        "confirm_duplicate must be a boolean"
      )

  defp invalid(error, words) do
    {:error, %{error | meaning: words}}
  end

  defp string(v) when is_binary(v), do: v
  defp string(_), do: ""
  defp line(v), do: v |> string() |> String.replace(~r/\s+/u, " ") |> String.trim()
end
