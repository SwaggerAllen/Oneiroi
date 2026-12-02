defmodule Oneiroi.Apsu.Docs.Features do
  @moduledoc """
  The spec's feature inventory as data (apsu#38): `design/features.yaml`
  holds the rows of `design/oneiroi-spec.md` §4, and the spec's table is
  rendered from it, so the rows diff as data and the table still reads
  as the spec.

  Four conversions, each the inverse of another, and pure:

    * `from_table/1` and `to_table/1`, the spec's Markdown table and the
      rows: a cell's `|` is written `\\|`, every row is
      `| id | feature | today | system |`.
    * `from_yaml/1` and `to_yaml/1`, the YAML file and the rows.

  The YAML is the subset `to_yaml/1` writes and nothing wider: a
  `features:` list, each entry an `id:` and its `feature:`, `today:` and
  `system:` in that order, the id a plain scalar and the rest
  double-quoted with `\\\\` and `\\"` the only escapes; whole-line
  comments and blank lines anywhere. Ordered keys and one deterministic
  spelling of every value (Scarlett's ask on the review thread, A6) keep
  a diff to the cell that changed. A wider YAML is a parser dependency
  this needs no more than the `gates` check does, so anything outside the
  subset is refused with its line rather than guessed at; its test reads
  the file with a full YAML parser too, so the subset stays YAML.

  The table sits in the spec between two comment lines, invisible when
  rendered: `<!-- oneiroi:features ... -->` and
  `<!-- oneiroi:features end -->`.
  """

  @keys ~w(feature today system)
  @open "<!-- oneiroi:features"
  @close "<!-- oneiroi:features end -->"
  @header "| # | Feature | Today | System |\n| --- | --- | --- | --- |"
  @id ~r/^F\d+[a-z]?$/
  @plain ~r/^[A-Za-z0-9][^"'#:\\]*$/

  @typedoc "One feature row."
  @type row :: %{id: String.t(), feature: String.t(), today: String.t(), system: String.t()}

  @typedoc "A refusal with the 1-based line it is about."
  @type refusal :: {:error, pos_integer(), String.t()}

  @doc "The comment lines the table sits between."
  @spec markers() :: {String.t(), String.t()}
  def markers, do: {@open, @close}

  ## The spec's table

  @doc "The table between the spec's markers, with the line it starts on."
  @spec table_in(String.t()) :: {:ok, String.t(), pos_integer()} | {:missing, String.t()}
  def table_in(spec) do
    lines = String.split(spec, "\n")

    with {:ok, open} <-
           marker(lines, &(String.starts_with?(&1, @open) and &1 != @close), "#{@open} ... -->"),
         {:ok, close} <- marker(lines, &(&1 == @close), @close),
         true <- close > open || {:missing, "#{@close} comes before #{@open}"} do
      {:ok, lines |> Enum.slice((open + 1)..(close - 1)//1) |> Enum.join("\n"), open + 2}
    end
  end

  defp marker(lines, found?, label) do
    case Enum.find_index(lines, found?) do
      nil -> {:missing, "has no #{label} line"}
      index -> {:ok, index}
    end
  end

  @doc "The spec with the table between its markers replaced by `rows`."
  @spec render_into(String.t(), [row()]) :: {:ok, String.t()} | {:missing, String.t()}
  def render_into(spec, rows) do
    with {:ok, _table, start} <- table_in(spec) do
      lines = String.split(spec, "\n")
      {before, rest} = Enum.split(lines, start - 1)
      after_table = Enum.drop_while(rest, &(&1 != @close))
      {:ok, Enum.join(before ++ [to_table(rows)] ++ after_table, "\n")}
    end
  end

  @doc "The Markdown table for `rows`, header included."
  @spec to_table([row()]) :: String.t()
  def to_table(rows) do
    Enum.join([@header | Enum.map(rows, &table_row/1)], "\n")
  end

  defp table_row(row) do
    "| " <> Enum.map_join([row.id | Enum.map(@keys, &cell(row, &1))], " | ", & &1) <> " |"
  end

  defp cell(row, key),
    do: row |> Map.fetch!(String.to_existing_atom(key)) |> String.replace("|", "\\|")

  @doc "The rows of a table `to_table/1` would write, or the line that is not one."
  @spec from_table(String.t()) :: {:ok, [row()]} | refusal()
  def from_table(table) do
    case String.split(table, "\n") do
      [head, rule | rows] ->
        if head <> "\n" <> rule == @header,
          do: rows |> Enum.with_index(3) |> collect(&parse_row/1),
          else: {:error, 1, "the table's header is not #{inspect(@header)}"}

      _short ->
        {:error, 1, "the table has no header"}
    end
  end

  defp parse_row({line, n}) do
    case Regex.split(~r/(?<!\\)\|/, line) do
      ["", id, feature, today, system, ""] ->
        cells =
          Enum.map([feature, today, system], &(&1 |> String.trim() |> String.replace("\\|", "|")))

        row = Map.new(Enum.zip([:id, :feature, :today, :system], [String.trim(id) | cells]))

        if table_row(row) == line,
          do: {:ok, row},
          else: {:error, n, "the row is not spelled as `| id | feature | today | system |`"}

      _other ->
        {:error, n, "the row has not four cells"}
    end
  end

  ## YAML

  @doc "The YAML file for `rows`, its comment heading included."
  @spec to_yaml([row()]) :: String.t()
  def to_yaml(rows) do
    """
    # The feature inventory of design/oneiroi-spec.md §4, one entry a row,
    # in the table's order (apsu#38). Edit the rows here, then run
    # `mix oneiroi.spec` to render the table into the spec; `mix
    # oneiroi.audit` fails while the two differ. Each entry is an id and
    # its feature, where it stands today and the systems that own it.
    features:
    """ <> Enum.map_join(rows, &yaml_row/1)
  end

  defp yaml_row(row) do
    "  - id: #{row.id}\n" <>
      Enum.map_join(@keys, fn key ->
        "    #{key}: #{quote_value(Map.fetch!(row, String.to_existing_atom(key)))}\n"
      end)
  end

  defp quote_value(value) do
    ~s(") <> (value |> String.replace("\\", "\\\\") |> String.replace(~s("), ~s(\\"))) <> ~s(")
  end

  @doc "The rows of a YAML file in the subset `to_yaml/1` writes, or the line that is outside it."
  @spec from_yaml(String.t()) :: {:ok, [row()]} | refusal()
  def from_yaml(text) do
    lines =
      text
      |> String.split("\n")
      |> Enum.with_index(1)
      |> Enum.reject(fn {line, _n} ->
        String.trim(line) == "" or String.starts_with?(String.trim_leading(line), "#")
      end)

    case lines do
      [{"features:", _n} | entries] -> entries |> Enum.chunk_every(4) |> collect(&yaml_entry/1)
      [{_other, n} | _rest] -> {:error, n, "the file opens with `features:`"}
      [] -> {:error, 1, "the file is empty"}
    end
  end

  defp yaml_entry([{id_line, n} | fields]) when length(fields) == 3 do
    with {:ok, id} <- yaml_id(id_line, n),
         {:ok, values} <- fields |> Enum.zip(@keys) |> collect(&yaml_field/1) do
      {:ok, Map.new([{:id, id} | Enum.zip(Enum.map(@keys, &String.to_existing_atom/1), values)])}
    end
  end

  defp yaml_entry([{_line, n} | _short]),
    do: {:error, n, "an entry is an id and its feature, today and system"}

  defp yaml_id(line, n) do
    with [_all, value] <- Regex.run(~r/^  - id: (.*)$/, line),
         {:ok, id} <- scalar(value, n),
         true <-
           Regex.match?(@id, id) || {:error, n, "#{inspect(id)} is not a feature id (F12, F32c)"} do
      {:ok, id}
    else
      nil -> {:error, n, "an entry opens with `  - id: F<n>`"}
      {:error, _n, _why} = refusal -> refusal
    end
  end

  defp yaml_field({{line, n}, key}) do
    case Regex.run(~r/^    #{key}: (.*)$/, line) do
      [_all, value] -> scalar(value, n)
      nil -> {:error, n, "expected `    #{key}: ...` here (the keys go feature, today, system)"}
    end
  end

  defp scalar(~s(") <> rest = value, n) do
    if String.ends_with?(rest, ~s(")) and String.length(rest) >= 1,
      do: unescape(String.slice(rest, 0..-2//1), n, ""),
      else: {:error, n, "#{value} opens a double-quoted string it does not close"}
  end

  defp scalar(value, n) do
    if Regex.match?(@plain, value),
      do: {:ok, String.trim_trailing(value)},
      else: {:error, n, "#{inspect(value)} must be double-quoted"}
  end

  defp unescape("", _n, acc), do: {:ok, acc}
  defp unescape("\\\\" <> rest, n, acc), do: unescape(rest, n, acc <> "\\")
  defp unescape("\\\"" <> rest, n, acc), do: unescape(rest, n, acc <> ~s("))
  defp unescape("\\" <> _rest, n, _acc), do: {:error, n, ~s(the only escapes are \\\\ and \\")}
  defp unescape(~s(") <> _rest, n, _acc), do: {:error, n, ~s(a " inside a value is written \\")}

  defp unescape(<<char::utf8, rest::binary>>, n, acc),
    do: unescape(rest, n, acc <> <<char::utf8>>)

  ## Shared

  defp collect(items, fun) do
    Enum.reduce_while(items, {:ok, []}, fn item, {:ok, acc} ->
      case fun.(item) do
        {:ok, value} -> {:cont, {:ok, [value | acc]}}
        {:error, _n, _why} = refusal -> {:halt, refusal}
      end
    end)
    |> case do
      {:ok, values} -> {:ok, Enum.reverse(values)}
      refusal -> refusal
    end
  end
end
