defmodule Mix.Tasks.Oneiroi.Test.Weights do
  @shortdoc "Rewrites test/partition_weights.txt from CI runs' --slowest-modules lines"
  @moduledoc """
  `mix oneiroi.test.weights <run id>...`: rewrites `test/partition_weights.txt`
  (apsu#88), the seconds each test file takes, from the `--slowest-modules`
  lines of those CI runs' `gates` jobs. `mix oneiroi.test` deals the suite's
  files to its partitions by these weights, so rebalancing after the suite
  has moved is one command:

      gh run list --workflow ci.yml --limit 10
      mix oneiroi.test.weights <id> <id> <id>

  A file named in a job's slowest list is weighed at the median of its
  times across the runs that name it. Every other file is weighed at one
  `default`: what the jobs' wall time leaves after the files they name,
  shared over the files of the suite they do not (the median over runs).
  Only files of the suite as it stands are kept.

  Reads each run's jobs and their logs through the `gh` CLI, which must be
  signed in; writes only the weights file.
  """
  use Mix.Task
  use Boundary, classify_to: Oneiroi.Application

  @path "test/partition_weights.txt"

  @impl Mix.Task
  def run([]), do: Mix.raise("usage: mix oneiroi.test.weights <run id>...")

  def run(ids) do
    all = Path.wildcard("test/**/*_test.exs")
    runs = for id <- ids, do: for(log <- job_logs(id), do: parse(log))
    {weights, default} = combine(runs, all)
    File.write!(@path, render(weights, default, ids))
    Mix.shell().info("#{@path}: #{map_size(weights)} files weighed, the rest at #{default} s")
  end

  @doc """
  What one job's log says: the `Finished in` seconds, the `Top n slowest`
  seconds, and each named file with its module's seconds. A log with no
  slowest list (a job that stopped before its tests ended) is `nil`.
  """
  @spec parse(String.t()) :: %{wall: float(), top: float(), files: %{String.t() => float()}} | nil
  def parse(log) do
    with [_, wall] <- Regex.run(~r/Finished in ([\d.]+) seconds/, log),
         [_, top] <- Regex.run(~r/Top \d+ slowest \(([\d.]+)s\)/, log) do
      files =
        for [_, ms, path] <-
              Regex.scan(~r/\((\d+(?:\.\d+)?)ms\)\s+\S*\s*\[(test\/[^\]]+_test\.exs)\]/, log),
            into: %{},
            do: {path, String.to_float(float(ms)) / 1000}

      %{wall: String.to_float(float(wall)), top: String.to_float(float(top)), files: files}
    end
  end

  @doc """
  The weights of `all`'s files from each run's parsed jobs (`nil`s
  skipped): a map of the named files, and the default for the others.
  """
  @spec combine([[map() | nil]], [String.t()]) :: {%{String.t() => float()}, float()}
  def combine(runs, all) do
    runs = for jobs <- runs, do: Enum.reject(jobs, &is_nil/1)

    weights =
      for {path, times} <-
            Enum.group_by(Enum.flat_map(runs, &named/1), &elem(&1, 0), &elem(&1, 1)),
          path in all,
          into: %{},
          do: {path, median(times)}

    {weights, default(runs, length(all))}
  end

  @doc "The file's text: a header saying how to regenerate it, the default, a line a file."
  @spec render(%{String.t() => float()}, float(), [String.t()]) :: String.t()
  def render(weights, default, ids) do
    header = """
    # Seconds each test file takes on CI (apsu#88): `mix oneiroi.test` deals the
    # suite's files to the partitions by these, heaviest first onto the lightest.
    # Regenerate, when the suite has moved or a partition runs long:
    #   gh run list --workflow ci.yml --limit 10
    #   mix oneiroi.test.weights <run id>...
    # From the `--slowest-modules` lines of the `gates` jobs of runs #{Enum.join(ids, " ")}.
    # A file not listed is weighed at `default`, the time the jobs' wall clock
    # leaves for the files their slowest lists do not name.
    """

    lines =
      for {path, s} <- Enum.sort_by(weights, fn {path, s} -> {-s, path} end),
          do: "#{:erlang.float_to_binary(s, decimals: 1)} #{path}\n"

    header <> "default #{:erlang.float_to_binary(default, decimals: 1)}\n" <> Enum.join(lines)
  end

  defp named(jobs), do: for(%{files: files} <- jobs, {path, s} <- files, do: {path, s})

  defp default(runs, count) do
    per_run =
      for jobs <- runs, jobs != [], named_count(jobs) < count do
        rest = Enum.sum(for j <- jobs, do: j.wall - j.top)
        max(rest, 0.0) / (count - named_count(jobs))
      end

    if per_run == [], do: 1.0, else: per_run |> median() |> max(0.1) |> Float.round(1)
  end

  defp named_count(jobs),
    do: jobs |> Enum.flat_map(&Map.keys(&1.files)) |> Enum.uniq() |> length()

  defp median(xs) do
    sorted = Enum.sort(xs)
    n = length(sorted)
    mid = div(n, 2)

    if rem(n, 2) == 1,
      do: Enum.at(sorted, mid),
      else: (Enum.at(sorted, mid - 1) + Enum.at(sorted, mid)) / 2
  end

  # "388" and "388.4" both read as floats.
  defp float(s), do: if(String.contains?(s, "."), do: s, else: s <> ".0")

  defp job_logs(id) do
    jq = ".jobs[] | select(.name | startswith(\"gates\")) | .databaseId"
    {ids, 0} = System.cmd("gh", ["run", "view", id, "--json", "jobs", "--jq", jq])

    for job <- String.split(ids) do
      {log, 0} = System.cmd("gh", ["api", "repos/{owner}/{repo}/actions/jobs/#{job}/logs"])
      log
    end
  end
end
