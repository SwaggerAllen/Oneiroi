defmodule Oneiroi.SDK.ReaderLoginTest do
  @moduledoc """
  The reader's one sign-in by hand (`reader.sh login`, xenia#15, xenia#21),
  under each platform override: on a Mac, Chrome opened by `open` and quit
  with Cmd-Q; under WSL2, Chrome for Linux in the distro, shown through
  WSLg, on the same profile folder, and the window closed. `open` and
  `google-chrome` are shims recording how they were started. The rest of
  the reader runs against the platform in the core's suite
  (`OneiroiWeb.ReaderKitTest`).
  """
  use ExUnit.Case, async: true

  @kit Path.expand("../../../reader", __DIR__)

  setup do
    root = Path.join(System.tmp_dir!(), "reader-login-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(root) end)
    bin = Path.join(root, "bin")
    reader = Path.join(root, "reader")
    File.mkdir_p!(bin)
    File.mkdir_p!(reader)

    for name <- ~w(open google-chrome) do
      File.write!(Path.join(bin, name), "#!/bin/sh\necho \"#{name} $*\" >> \"#{root}/started\"\n")
      File.chmod!(Path.join(bin, name), 0o755)
    end

    %{root: root, bin: bin, reader: reader}
  end

  defp login(ctx, platform) do
    {out, 0} =
      System.cmd("bash", [Path.join(@kit, "bin/reader.sh"), "login"],
        env: [
          {"ONEIROI_PLATFORM", platform},
          {"ONEIROI_READER_DIR", ctx.reader},
          {"ONEIROI_READER_CONFIG", Path.join(ctx.root, "config")},
          {"PATH", "#{ctx.bin}:#{System.get_env("PATH")}"}
        ],
        stderr_to_stdout: true
      )

    {out, File.read!(Path.join(ctx.root, "started"))}
  end

  test "on a Mac it opens Chrome on her profile and says to quit it with Cmd-Q", ctx do
    {out, started} = login(ctx, "mac")
    profile = Path.join(ctx.reader, "browser-profile")

    assert out =~ "opening Chrome on the substack profile: sign in, then quit Chrome (Cmd-Q)"

    assert started ==
             "open -na Google Chrome --args --user-data-dir=#{profile} --no-first-run https://substack.com/sign-in\n"

    assert File.dir?(profile)
  end

  test "under WSL2 it opens Chrome for Linux through WSLg on the same profile and says to close the window",
       ctx do
    {out, started} = login(ctx, "wsl")
    profile = Path.join(ctx.reader, "browser-profile")

    assert out =~
             "opening Chrome on the substack profile through WSLg: sign in, then close the window"

    refute out =~ "Cmd-Q"

    assert started ==
             "google-chrome --user-data-dir=#{profile} --no-first-run https://substack.com/sign-in\n"

    assert out =~ "the window is closed; the substack profile keeps the sign-in"
  end
end
