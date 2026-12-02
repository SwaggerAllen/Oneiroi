defmodule Oneiroi.Apsu.Policies.SubscriptionsTest do
  @moduledoc """
  conventions §16, apsu#39: a subscription new to the log is never strong
  from its origin. The 2026-12-02 outage, three strong subscriptions
  replaying the whole log while every strong dispatch waited, is the
  first case below.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Apsu.Policies.Subscriptions

  setup do
    dir = Path.join(System.tmp_dir!(), "oneiroi-subs-#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(dir, "lib/x"))
    File.mkdir_p!(Path.join(dir, "priv"))
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, dir: dir, scope: Path.join(dir, "lib/**/*.ex")}
  end

  defp lib(dir, body), do: File.write!(Path.join(dir, "lib/x/s.ex"), body)
  defp lock(dir, body), do: File.write!(Path.join(dir, "priv/subscriptions.lock"), body)

  test "a new strong subscription from the origin is reported, by option and by default", ctx do
    lock(ctx.dir, "# none yet\n")

    lib(ctx.dir, """
    defmodule A do
      use Oneiroi.Handler, application: Oneiroi.Commanded, name: "a_roster", consistency: :strong, start_from: :origin
    end
    defmodule B do
      use Oneiroi.Projection, name: "b_rows"
    end
    """)

    assert [a, b] = Subscriptions.run(ctx.scope)
    assert a =~ "s.ex:2: subscriptions: a_roster is strong and replays the log from its origin"
    assert b =~ "s.ex:5: subscriptions: b_rows is strong"
  end

  test "eventual, from :current, or caught up and locked, it passes", ctx do
    lock(ctx.dir, "c_old  # caught up 2026-11-01\n")

    lib(ctx.dir, """
    defmodule A do
      use Oneiroi.Handler, application: Oneiroi.Commanded, name: "a_new", consistency: :eventual
    end
    defmodule B do
      use Oneiroi.Projection, name: "b_new", consistency: :eventual, start_from: :current
    end
    defmodule C do
      use Oneiroi.Projection, name: "c_old"
    end
    defmodule D do
      use Commanded.Event.Handler, application: Oneiroi.Commanded, name: "d_new", consistency: :strong, start_from: :current
    end
    """)

    assert Subscriptions.run(ctx.scope) == []
  end

  test "the lock is a claim about the tree: a stale name, a missing note, a name twice", ctx do
    lock(ctx.dir, "gone  # renamed away\nkept\nkept  # again\n")

    lib(ctx.dir, """
    defmodule A do
      use Oneiroi.Projection, name: "kept"
    end
    """)

    problems = Subscriptions.run(ctx.scope)

    assert Enum.any?(
             problems,
             &(&1 =~ "subscriptions.lock:2: subscriptions: an entry carries its note")
           )

    assert Enum.any?(
             problems,
             &(&1 =~ "subscriptions.lock:3: subscriptions: kept is locked twice")
           )

    assert Enum.any?(problems, &(&1 =~ "subscriptions.lock:1: subscriptions: gone is locked but"))
    assert length(problems) == 3
  end

  test "an option it cannot read is reported; the escape covers it, and an idle one is reported",
       ctx do
    lock(ctx.dir, "")

    lib(ctx.dir, """
    defmodule A do
      use Oneiroi.Projection, name: @name
      # oneiroi:allow subscriptions (a macro forwarding its caller's options)
      use Commanded.Event.Handler, unquote(opts)
      # oneiroi:allow subscriptions
      use Oneiroi.Projection, name: "fine", consistency: :eventual
    end
    """)

    assert [unread, idle] = Subscriptions.run(ctx.scope)
    assert unread =~ "s.ex:2: subscriptions: a use of Oneiroi.Projection whose name"
    assert idle =~ "s.ex:5: oneiroi:allow subscriptions excuses nothing"
  end

  test "no lock beside the tree is reported, never read as empty", ctx do
    lib(ctx.dir, "defmodule A, do: nil\n")
    assert [missing] = Subscriptions.run(ctx.scope)
    assert missing =~ "subscriptions.lock: subscriptions: cannot be read"
  end
end
