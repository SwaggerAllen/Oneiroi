defmodule Oneiroi.SimaQian.Repos.Contents do
  @moduledoc """
  Gitea's JSON as it streams, with every `"content"` string taken out of
  it (sima-qian#100): the rest is kept to be decoded, and the content's
  bytes are folded as they arrive or dropped, never held whole.

  Gitea's change-files call answers each file it committed with that
  file's whole content in base64, and a blob read is its bytes in base64
  inside JSON. Decoded whole, a day file of a hundred and fifty
  megabytes was its bytes, their base64 and the answer's base64 again in
  the job's process, and the nightly backup was killed for memory every
  night from 2026-12-21 to 12-29 (the memory watch: the job's process
  at 934MB of binaries inside `Jason.Decoder.string/6`, 2026-12-29).

  A `"content"` value is written back as `null`, so the kept JSON
  still decodes. Gitea writes its JSON compact, so the key is matched as
  `"content":"`.
  """

  @marker ~s("content":")
  # Kept between chunks while no marker is found: one byte short of it,
  # so a marker cut across two chunks is still found.
  @tail byte_size(@marker) - 1

  @typedoc "A fold of the content's bytes as they stream, or nil to drop them."
  @type fold :: (binary(), term() -> term()) | nil

  @opaque t :: %{
            mode: :out | :in | :escape,
            tail: binary(),
            kept: iodata(),
            fold: fold(),
            acc: term()
          }

  @doc "A reader that drops content, or folds its raw base64 text through `fold` from `acc`."
  @spec new(fold(), term()) :: t()
  def new(fold \\ nil, acc \\ nil),
    do: %{mode: :out, tail: "", kept: [], fold: fold, acc: acc}

  @doc "One more chunk of the answer."
  @spec feed(t(), binary()) :: t()
  def feed(%{mode: :out, tail: tail} = s, chunk) do
    data = tail <> chunk

    case :binary.match(data, @marker) do
      {at, len} ->
        # Up to and with the key and its colon; the value is null.
        kept = [s.kept, binary_part(data, 0, at + len - 1), "null"]
        rest = binary_part(data, at + len, byte_size(data) - at - len)
        feed(%{s | mode: :in, tail: "", kept: kept}, rest)

      :nomatch ->
        keep = max(byte_size(data) - @tail, 0)

        %{
          s
          | kept: [s.kept, binary_part(data, 0, keep)],
            tail: binary_part(data, keep, byte_size(data) - keep)
        }
    end
  end

  def feed(%{mode: :escape} = s, <<>>), do: s

  # The character after a backslash is content, whatever it is: base64
  # has none, and a string is only ended by a quote no backslash escapes.
  def feed(%{mode: :escape} = s, <<c, rest::binary>>),
    do: feed(%{s | mode: :in, acc: fold(s, <<c>>)}, rest)

  def feed(%{mode: :in} = s, chunk) do
    case :binary.match(chunk, ["\"", "\\"]) do
      {at, 1} ->
        part = binary_part(chunk, 0, at)
        rest = binary_part(chunk, at + 1, byte_size(chunk) - at - 1)

        if binary_part(chunk, at, 1) == "\"",
          do: feed(%{s | mode: :out, acc: fold(s, part)}, rest),
          else: feed(%{s | mode: :escape, acc: fold(s, part)}, rest)

      :nomatch ->
        %{s | acc: fold(s, chunk)}
    end
  end

  defp fold(%{fold: nil}, _bytes), do: nil
  defp fold(%{acc: acc}, ""), do: acc
  defp fold(%{fold: fold, acc: acc}, bytes), do: fold.(bytes, acc)

  @doc "The kept JSON, every content written as null, and the fold's result."
  @spec finish(t()) :: {binary(), term()}
  def finish(%{kept: kept, tail: tail, acc: acc}), do: {IO.iodata_to_binary([kept, tail]), acc}

  @doc "The JSON of `body` with its contents dropped, as `finish/1` keeps it."
  @spec strip(binary()) :: binary()
  def strip(body), do: new() |> feed(body) |> finish() |> elem(0)

  @doc """
  A fold that decodes base64 as it streams into a running hash
  (`:crypto.hash_update/2`): the acc is `{hash, the base64 not yet
  decoded (at most three characters), bytes hashed}`. `hash_final/1`
  ends it.
  """
  @spec hash_fold(binary(), {term(), binary(), non_neg_integer()}) ::
          {term(), binary(), non_neg_integer()}
  def hash_fold(text, {hash, held, n}) do
    data = held <> String.replace(text, ["\n", "\r"], "")
    usable = div(byte_size(data), 4) * 4
    <<now::binary-size(usable), later::binary>> = data
    bytes = Base.decode64!(now)
    {:crypto.hash_update(hash, bytes), later, n + byte_size(bytes)}
  end

  @doc "The hash a `hash_fold/2` ran into and the bytes it hashed, or an error when its base64 did not end whole."
  @spec hash_final({term(), binary(), non_neg_integer()}) ::
          {:ok, binary(), non_neg_integer()} | :error
  def hash_final({hash, "", n}), do: {:ok, :crypto.hash_final(hash), n}
  def hash_final(_unfinished), do: :error

  @doc """
  The request body of a change-files call, streamed (sima-qian#100):
  `meta` the call's own fields, each file a map whose `:content`, when it
  has one, is bytes or `{:file, path}`, a staged file read in pieces and
  encoded as it is sent, never held whole. `{body, bytes}`, the bytes
  being the body's exact length, for its content-length.
  """
  @spec body(map(), [map()]) :: {Enumerable.t(), non_neg_integer()}
  def body(meta, files) do
    open = String.replace_suffix(Jason.encode!(meta), "}", ~s(,"files":[))

    pieces = [
      open | files |> Enum.map(&file_pieces/1) |> Enum.intersperse([","]) |> Enum.concat()
    ]

    pieces = pieces ++ ["]}"]
    {Stream.flat_map(pieces, &piece/1), pieces |> Enum.map(&piece_size/1) |> Enum.sum()}
  end

  defp file_pieces(%{content: content} = file) do
    head = file |> Map.delete(:content) |> Jason.encode!() |> String.replace_suffix("}", "")
    [head, ~s(,"content":"), {:base64, content}, ~s("})]
  end

  defp file_pieces(file), do: [Jason.encode!(file)]

  # A staged file is read three bytes in every four sent, so each piece
  # encodes whole and their concatenation is the file's base64.
  # sobelow_skip ["Traversal.FileModule"]
  defp piece({:base64, {:file, path}}),
    do: path |> File.stream!(3 * 65_536) |> Stream.map(&Base.encode64/1)

  defp piece({:base64, bytes}), do: [bytes |> IO.iodata_to_binary() |> Base.encode64()]
  defp piece(binary) when is_binary(binary), do: [binary]

  # sobelow_skip ["Traversal.FileModule"]
  defp piece_size({:base64, {:file, path}}), do: b64_size(File.stat!(path).size)
  defp piece_size({:base64, bytes}), do: b64_size(IO.iodata_length(bytes))
  defp piece_size(binary) when is_binary(binary), do: byte_size(binary)

  defp b64_size(n), do: div(n + 2, 3) * 4
end
