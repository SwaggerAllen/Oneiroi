defmodule Oneiroi.Janus.GoldenWakesTest do
  @moduledoc """
  The golden wakes (janus#75): a full dry run, house to cutover, wakes
  every resident with exactly what it woke them with when the file was
  recorded: the same jobs, in the same order, to the same residents, in
  the same sessions, tagged the same, their notes the same to the byte.
  The step registry moves the succession's steps over one at a time;
  this is what proves each move kept every wake. A change meant to
  change a wake records the file again, on purpose, in its own commit:

      GOLDEN_WAKES=record mix test test/oneiroi/janus/golden_wakes_test.exs
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Fixtures.GoldenWakes

  test "a full walk enqueues the recorded wakes, timers and relays, in order" do
    ctx = GoldenWakes.walk()
    got = GoldenWakes.capture(ctx)

    if System.get_env("GOLDEN_WAKES") == "record" do
      GoldenWakes.record!(got)
    end

    want = GoldenWakes.recorded()

    assert want == got, """
    The walk's wakes departed from #{GoldenWakes.path()} (#{length(want)} recorded, #{length(got)} now):

    #{GoldenWakes.diff(want, got, if(want != got, do: GoldenWakes.texts(ctx), else: []))}

    If the change is meant to change what residents are woken with, record
    the file again and commit it with the change that meant it:

        GOLDEN_WAKES=record mix test test/oneiroi/janus/golden_wakes_test.exs
    """
  end
end
