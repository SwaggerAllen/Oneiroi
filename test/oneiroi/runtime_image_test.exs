defmodule Oneiroi.RuntimeImageTest do
  @moduledoc "The image the service runs carries every binary the code runs."
  use ExUnit.Case, async: true

  alias Oneiroi.SimaQian.Git

  # The build stage installs git for its own use, so everything that
  # runs during the build or in CI finds it. The runtime stage did not,
  # and the first real import on production answered 500 on `enoent`
  # (2026-11-01). Nothing that runs before a deploy runs in that stage,
  # so this reads the Dockerfile instead.

  @root Path.expand("../..", __DIR__)

  test "only the git port runs an external binary" do
    callers =
      Path.wildcard(Path.join(@root, "lib/**/*.ex"))
      |> Enum.filter(&(File.read!(&1) =~ ~r/System\.cmd\(|:os\.cmd\(|Port\.open\(/))
      |> Enum.map(&Path.relative_to(&1, @root))

    # A new caller is a new binary the runtime image has to carry: name
    # it in the Dockerfile's last stage and in the test below. The
    # audit's checks run in the build stage and in CI alone, never in
    # the service (`mix oneiroi.audit`), so their callers are listed
    # apart: the docs check reads `git ls-files` (apsu#37), and the
    # docs reader's `--text` reads a pointer's old text from git
    # (apsu#77), a development tool the service never runs, as is the
    # weights task, which reads CI's logs through `gh` (apsu#88), and the
    # split task's `--verify`, which reads the old docs from git (apsu#91).
    build_time = [
      "lib/mix/tasks/oneiroi.docs.split.ex",
      "lib/mix/tasks/oneiroi.test.weights.ex",
      "lib/oneiroi/apsu/docs/graph.ex",
      "lib/oneiroi/apsu/policies/docs.ex"
    ]

    assert callers -- build_time == ["lib/oneiroi/sima_qian/git.ex"]
  end

  test "the runtime stage installs the git port's binary" do
    runtime =
      Path.join(@root, "Dockerfile")
      |> File.read!()
      |> String.split(~r/^FROM /m)
      |> List.last()

    installs =
      Regex.scan(~r/apt-get install[^&]*/, runtime)
      |> Enum.flat_map(fn [line] -> String.split(line, ~r/[\s\\]+/, trim: true) end)

    assert Git.binary() in installs
  end

  # The truss daemon's releases are built by a stage of this image and
  # served by the app (truss#3): the runtime stage carries them, points
  # TRUSS_RELEASE_DIR at them, and puts the same build's manifest where
  # the kit's pin is read from, so setup checks a download against the
  # binaries actually served.
  test "the runtime stage carries the truss stage's releases, serves them and pins them in the kit" do
    dockerfile = File.read!(Path.join(@root, "Dockerfile"))
    assert dockerfile =~ ~r/^FROM \S+ AS truss$/m
    assert dockerfile =~ "RUN sh truss/scripts/release.sh /truss-releases"

    runtime = dockerfile |> String.split(~r/^FROM /m) |> List.last()
    assert runtime =~ "COPY --from=truss /truss-releases /app/truss-releases"

    assert runtime =~
             "COPY --from=truss /truss-releases/releases.json /app/source/truss/releases.json"

    assert runtime =~ "ENV TRUSS_RELEASE_DIR=/app/truss-releases"
    # The pin lands after the source is copied in, or the source's
    # all-null pin would replace it.
    {source_at, _} = :binary.match(runtime, "COPY --from=build /source /app/source")
    {pin_at, _} = :binary.match(runtime, "/app/source/truss/releases.json")
    assert pin_at > source_at
  end
end
