defmodule Mix.Tasks.Oneiroi.Test do
  @shortdoc "Runs mix test, its heavy files placed by test/partitions.txt when partitioned"
  @moduledoc """
  `mix test`'s last step (the `test` alias in `mix.exs`, apsu#58): split
  into partitions (`--partitions n` above 1, `MIX_TEST_PARTITION` naming
  this one), it hands `mix test` this partition's files by name, so the
  gate line stays `mix test --partitions …` everywhere it is written.

  Mix deals the suite's files round-robin over their sorted names, so a
  file added anywhere moves every file after it, and the few heavy ones
  stack wherever they land. `test/partitions.txt` pins those few, a line
  each, `<partition> <path>`; a line `rest <partition>…` names the
  partitions every other file is dealt to, round-robin over the sorted
  rest as Mix deals them (all of them when no line says). A pinned file
  that no longer exists, a partition outside `1..n`, or a partition left
  with no files stops the run.

  Unpartitioned, or given files of its own, it is `mix test` unchanged.
  """
  use Mix.Task
  use Boundary, classify_to: Oneiroi.Application

  @map "test/partitions.txt"

  @impl Mix.Task
  def run(args), do: Mix.Task.run("test", args(args, System.get_env("MIX_TEST_PARTITION")))

  @doc """
  The arguments `mix test` runs with: `args` as given, or, partitioned
  with no files named, this partition's files in place of `--partitions`.
  """
  @spec args([String.t()], String.t() | nil) :: [String.t()]
  def args(args, partition) do
    case partitions(args) do
      {total, rest} when is_integer(total) and total > 1 ->
        if Enum.any?(rest, &file?/1),
          do: args,
          else: files(this(partition, total), total) ++ rest

      _unpartitioned ->
        args
    end
  end

  @doc """
  The files of partition `p`: those `map` pins to it, then, when `p` is
  one of the map's `rest` partitions, its share of every file the map
  does not name, dealt round-robin over their sorted names.
  """
  @spec assign(
          [String.t()],
          %{pins: %{String.t() => pos_integer()}, rest: [pos_integer()]},
          pos_integer()
        ) ::
          [String.t()]
  def assign(all, %{pins: pins, rest: rest_to}, p) do
    rest = all |> Enum.reject(&Map.has_key?(pins, &1)) |> Enum.sort()
    n = length(rest_to)

    dealt =
      for {f, i} <- Enum.with_index(rest), n > 0, Enum.at(rest_to, rem(i, n)) == p, do: f

    Enum.sort(for({f, ^p} <- pins, do: f) ++ dealt)
  end

  @doc """
  Reads the map: `<partition> <path>` a pin, `rest <partition>…` where
  the others go (every partition of `total` when no line says), `#` a
  comment.
  """
  @spec map(String.t(), pos_integer()) :: %{
          pins: %{String.t() => pos_integer()},
          rest: [pos_integer()]
        }
  def map(text, total) do
    lines =
      for line <- String.split(text, "\n"),
          line = line |> String.replace(~r/#.*/, "") |> String.trim(),
          line != "",
          do: String.split(line)

    rest =
      case for(["rest" | ps] <- lines, do: ps) do
        [] -> Enum.to_list(1..total)
        [ps] when ps != [] -> Enum.map(ps, &partition!(&1, total))
        _other -> Mix.raise("#{@map}: one `rest` line, naming at least one partition")
      end

    pins =
      for words <- lines, hd(words) != "rest", into: %{} do
        case words do
          [p, path] -> {path, partition!(p, total)}
          _other -> Mix.raise("#{@map}: \"#{Enum.join(words, " ")}\" is not `partition path`")
        end
      end

    %{pins: pins, rest: rest}
  end

  defp files(p, total) do
    all = Path.wildcard("test/**/*_test.exs")
    map = map(if(File.exists?(@map), do: File.read!(@map), else: ""), total)

    for {path, _p} <- map.pins,
        path not in all,
        do: Mix.raise("#{@map}: #{path} is not a test file of the suite")

    case assign(all, map, p) do
      [] -> Mix.raise("partition #{p} of #{total} has no test files")
      files -> files
    end
  end

  defp this(partition, total) do
    case partition && Integer.parse(partition) do
      {p, ""} when p in 1..total//1 -> p
      _other -> Mix.raise("MIX_TEST_PARTITION must be 1..#{total}, got #{inspect(partition)}")
    end
  end

  # `--partitions n` or `--partitions=n`, taken out of the arguments.
  defp partitions(args) do
    case Enum.split_while(
           args,
           &(&1 != "--partitions" and not String.starts_with?(&1, "--partitions="))
         ) do
      {before, ["--partitions", n | rest]} -> {integer(n), before ++ rest}
      {before, ["--partitions=" <> n | rest]} -> {integer(n), before ++ rest}
      _none -> {nil, args}
    end
  end

  defp integer(n) do
    case Integer.parse(n) do
      {i, ""} -> i
      _other -> nil
    end
  end

  defp partition!(p, total) do
    case integer(p) do
      i when is_integer(i) and i in 1..total//1 -> i
      _other -> Mix.raise("#{@map}: #{inspect(p)} is not a partition of 1..#{total}")
    end
  end

  # A file named to run, `test/x_test.exs` or `test/x_test.exs:12`.
  defp file?("-" <> _switch), do: false
  defp file?(arg), do: arg |> String.replace(~r/:\d+$/, "") |> File.exists?()
end
