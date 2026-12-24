defmodule Mix.Tasks.Oneiroi.Test do
  @shortdoc "Runs mix test, its files dealt to partitions by test/partition_weights.txt"
  @moduledoc """
  `mix test`'s last step (the `test` alias in `mix.exs`, apsu#58, apsu#88):
  split into partitions (`--partitions n` above 1, `MIX_TEST_PARTITION`
  naming this one), it hands `mix test` this partition's files by name, so
  the gate line stays `mix test --partitions …` everywhere it is written.

  Mix deals the suite's files round-robin over their sorted names, so a
  file added anywhere moves every file after it, and the heavy ones stack
  wherever they land. Here `test/partitions.txt` pins a few files, a line
  each, `<partition> <path>`, and a line `rest <partition>…` names the
  partitions every other file is dealt to (all of them when no line says).
  The rest are dealt by weight, the seconds in `test/partition_weights.txt`
  (`default <seconds>` for a file it does not list): heaviest first, each
  onto the lightest of those partitions, whose load starts at the weight
  of its pins; ties go to the lower partition and the lower path, so the
  same tree always deals the same. `mix oneiroi.test.weights` rewrites the
  weights from CI runs. A pinned file that no longer exists, a partition
  outside `1..n`, or a partition left with no files stops the run.

  Unpartitioned, or given files of its own, it is `mix test` unchanged.
  """
  use Mix.Task
  use Boundary, classify_to: Oneiroi.Application

  @map "test/partitions.txt"
  @weights "test/partition_weights.txt"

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
  Every partition's files: the pins to it, and the rest dealt by weight.
  `weights` is `%{default: seconds, files: %{path => seconds}}`.
  """
  @spec deal(
          [String.t()],
          %{pins: %{String.t() => pos_integer()}, rest: [pos_integer()]},
          %{default: number(), files: %{String.t() => number()}}
        ) :: %{pos_integer() => [String.t()]}
  def deal(all, %{pins: pins, rest: rest_to}, weights) do
    weight = fn f -> Map.get(weights.files, f, weights.default) end

    loads =
      for p <- rest_to, into: %{}, do: {p, Enum.sum(for {f, ^p} <- pins, do: weight.(f))}

    free =
      all
      |> Enum.reject(&Map.has_key?(pins, &1))
      |> Enum.sort_by(&{-weight.(&1), &1})

    {_loads, dealt} =
      Enum.reduce(free, {loads, %{}}, fn f, {loads, dealt} ->
        {p, _} = Enum.min_by(loads, fn {p, load} -> {load, p} end, fn -> {nil, 0} end)
        {Map.update!(loads, p, &(&1 + weight.(f))), Map.update(dealt, p, [f], &[f | &1])}
      end)

    for p <- 1..max(Enum.max([0 | Map.values(pins)] ++ rest_to), 1), into: %{} do
      {p, Enum.sort(for({f, ^p} <- pins, do: f) ++ Map.get(dealt, p, []))}
    end
  end

  @doc "The files of partition `p`, as `deal/3` deals them."
  @spec assign([String.t()], map(), map(), pos_integer()) :: [String.t()]
  def assign(all, map, weights, p), do: all |> deal(map, weights) |> Map.get(p, [])

  @doc """
  Reads the weights: `<seconds> <path>` a file, `default <seconds>` the
  others (1 second when no line says), `#` a comment.
  """
  @spec weights(String.t()) :: %{default: number(), files: %{String.t() => number()}}
  def weights(text) do
    lines =
      for line <- String.split(text, "\n"),
          line = line |> String.replace(~r/#.*/, "") |> String.trim(),
          line != "",
          do: String.split(line)

    default =
      Enum.find_value(lines, 1.0, fn
        ["default", s] -> seconds!(s)
        _ -> nil
      end)

    files =
      for words <- lines, hd(words) != "default", into: %{} do
        case words do
          [s, path] -> {path, seconds!(s)}
          _other -> Mix.raise("#{@weights}: \"#{Enum.join(words, " ")}\" is not `seconds path`")
        end
      end

    %{default: default, files: files}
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

    weights = weights(if(File.exists?(@weights), do: File.read!(@weights), else: ""))

    case assign(all, map, weights, p) do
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

  defp seconds!(s) do
    case Float.parse(s) do
      {x, ""} when x >= 0 -> x
      _other -> Mix.raise("#{@weights}: #{inspect(s)} is not a number of seconds")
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
