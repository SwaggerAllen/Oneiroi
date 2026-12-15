defmodule Oneiroi.SDK.ReaderModelTest do
  @moduledoc """
  The reader's headless runs name their model (xenia#24): Opus unless
  `ONEIROI_READER_MODEL` names another, never the account's default.
  """
  use ExUnit.Case, async: true

  import Oneiroi.SDK.ReaderHarness

  setup do
    ctx = new("wsl")
    on_exit(fn -> cleanup(ctx) end)
    ctx
  end

  test "a run names opus when nothing sets the model", ctx do
    reply_waiting(ctx)
    {_out, 0} = run(ctx, ["send"])
    assert model_flags(ctx) == "opus\n"
  end

  test "ONEIROI_READER_MODEL names the run's model", ctx do
    reply_waiting(ctx)
    {_out, 0} = run(ctx, ["send"], env: [{"ONEIROI_READER_MODEL", "sonnet"}])
    assert model_flags(ctx) == "sonnet\n"
  end
end
