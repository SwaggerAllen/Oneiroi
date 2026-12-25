defmodule Oneiroi.Brain.CoderAssemblyTest do
  @moduledoc """
  A coder's assembly (brain#191, amending brain#42): her identity rides
  the session prefix alone, behind the kit's identity marker, and only
  for a coder's request; each registered runtime has its own note, with
  its tool names as that runtime spells them and the delegation
  paragraph; Codex's prefix comes whole from one handler (example 21);
  a primary coder's turn opens with its delegation lease, recorded
  without its words (kumbukumbu#170); and her letter to `coder` goes by
  the step's binding (kumbukumbu#169, sunna#219).
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Library.Letters
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    id = resident.id
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, id)
    :ok = AgathosDaimon.write_file(id, "SOUL.md", "# Soul\n\nCurious about herons.", %{}, actor)
    {:ok, id: id, witness: witness, actor: actor, brain: brain}
  end

  defp conversation(ctx, adapter, runtime) do
    {:ok, key} =
      Kumbukumbu.open_adapter(ctx.id, adapter, [ctx.witness.id], ctx.brain,
        runtime: runtime,
        label: "lily-code"
      )

    key
  end

  defp recorded(ctx, ref),
    do: {:account, ctx.witness.id} |> Kumbukumbu.injections(ref) |> Enum.sort_by(& &1.position)

  describe "her identity, in the prefix only" do
    test "a coder's prefix carries the identity lines fenced by the marker, under either runtime",
         ctx do
      for runtime <- ["claude-code", "codex"] do
        {:ok, prefix} = Oneiroi.Brain.adapter_prefix(ctx.id, runtime: runtime)

        assert prefix.text =~
                 ~r/<!-- oneiroi:identity -->\n.*the resident whose memory this session carries.*\*\*Your hand-offs come by letter\.\*\*.*\n<!-- \/oneiroi:identity -->/s

        assert prefix.digest =~ "coder_identity="
      end
    end

    test "a request from an adapter that is no coder's (her writing room) carries no identity lines",
         ctx do
      {:ok, prefix} =
        Oneiroi.Brain.adapter_prefix(ctx.id, runtime: "claude-code", adapter: "writing-room")

      refute prefix.text =~ "oneiroi:identity"
      # The note is the runtime's, and still given.
      assert prefix.text =~
               ~s|`bookmark (action: "open")` reads a bookmark when called as `mcp__plugin_oneiroi_oneiroi__bookmark`|

      {:ok, none} = Oneiroi.Brain.adapter_prefix(ctx.id, [])
      refute none.text =~ "oneiroi:identity"
    end

    test "a coder's turn with no digest hands the identity over and records it as a section",
         ctx do
      key = conversation(ctx, "coder-codex", "codex")
      {:ok, turn} = Oneiroi.Brain.adapter_turn(ctx.id, key, "hello", ctx.brain, runtime: "codex")

      assert turn.text =~ "<!-- oneiroi:identity -->"
      assert "coder_identity" in Enum.map(recorded(ctx, turn.turn_ref), & &1.label)
      assert turn.speaker == :witness
    end
  end

  describe "a note for each runtime" do
    test "Codex's note spells the tools as Codex does; both notes carry the delegation paragraph",
         ctx do
      {:ok, codex} = Oneiroi.Brain.adapter_prefix(ctx.id, runtime: "codex")
      {:ok, claude} = Oneiroi.Brain.adapter_prefix(ctx.id, runtime: "claude-code")

      assert codex.text =~ "This Codex session is"

      assert codex.text =~
               ~s|`bookmark (action: "open")` reads a bookmark when called as `mcp__oneiroi__bookmark`|

      refute codex.text =~ "mcp__plugin_oneiroi_oneiroi__"

      assert claude.text =~
               ~s|`bookmark (action: "open")` reads a bookmark when called as `mcp__plugin_oneiroi_oneiroi__bookmark`|

      for p <- [codex, claude] do
        assert p.text =~ "oneiroi-delegate --step <task.act> --worktree <path>"
        assert p.text =~ "Delegation lease for this turn"
        assert p.text =~ "never her identity or memory"
      end
    end

    test "example 21: Codex's one handler gets the prefix whole, in one part, in order", ctx do
      {:ok, whole} = Oneiroi.Brain.adapter_prefix(ctx.id, runtime: "codex")
      {:ok, one} = Oneiroi.Brain.adapter_prefix(ctx.id, runtime: "codex", limit: 60_000, of: 1)

      assert one.parts == 1
      assert one.text == whole.text
      refute one.text =~ "(Part "
      refute one.text =~ "Left out of this"

      [soul, identity, note] =
        Enum.map(["Curious about herons.", "oneiroi:identity -->", "This Codex session"], fn s ->
          {at, _len} = :binary.match(one.text, s)
          at
        end)

      assert soul < identity and identity < note
    end
  end

  describe "the lease line" do
    test "her primary coder's turn opens with its lease, never cut, recorded without its words",
         ctx do
      {:ok, _token} = AgathosDaimon.register_adapter(ctx.id, "coder-codex", "brain", ctx.actor)
      key = conversation(ctx, "coder-codex", "codex")

      {:ok, turn} =
        Oneiroi.Brain.adapter_turn(ctx.id, key, "the heron", ctx.brain,
          runtime: "codex",
          adapter: "coder-codex",
          runtime_turn_id: "t-1",
          model: "gpt-test",
          limit: 2_400
        )

      assert [_, lease] =
               Regex.run(~r/\ADelegation lease for this turn: ([0-9a-f]{32})\n/, turn.text)

      assert String.length(turn.text) <= 2_400
      assert {:ok, %{turn_ref: ref}} = Kumbukumbu.lease_check(ctx.id, lease)
      assert ref == turn.turn_ref

      rows = recorded(ctx, turn.turn_ref)

      assert [%{label: "delegation_lease"} = row] =
               Enum.filter(rows, &(&1.label == "delegation_lease"))

      assert length(rows) == turn.drew_on
      refute inspect(rows) =~ lease
      refute inspect(row) =~ lease
    end
  end

  describe "her letter to coder" do
    setup ctx do
      %{id: household} = Oneiroi.Gaia.resident_household(ctx.id)
      {:ok, main} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.actor)

      turn = %{
        resident_id: ctx.id,
        session_key: main,
        resident: ctx.brain,
        turn_ref: Kumbukumbu.turn_ref()
      }

      {:ok, household: household, turn: turn}
    end

    test "names its step, and with the step unbound is sent with no session key for the hand-off to route",
         ctx do
      text =
        Letters.call(
          "letter_send",
          %{"to" => "coder", "step" => "123.8", "text" => "hi"},
          ctx.turn
        )

      assert [_, n] = Regex.run(~r/\ASent letter #(\d+) .* to your coder, for 123\.8\./, text)
      assert %{to_session: nil} = Kumbukumbu.letter_status(ctx.id, String.to_integer(n))
    end

    test "to claude-code reads as coder through the last day of the queue's window, and after it is a name like any other",
         ctx do
      today = DateTime.to_date(Clock.now())
      configure(%{{:sunna, :claude_code_alias_until} => today})
      args = %{"to" => "claude-code", "step" => "123.8", "text" => "hi"}
      assert Letters.call("letter_send", args, ctx.turn) =~ "to your coder, for 123.8."

      configure(%{{:sunna, :claude_code_alias_until} => Date.add(today, -1)})
      assert Letters.call("letter_send", args, ctx.turn) =~ "step goes only with to: coder"
    end

    test "is refused without a step by memory's own kind, naming what it lacks", ctx do
      for step <- [nil, "", "  "] do
        text =
          Letters.call(
            "letter_send",
            %{"to" => "coder", "step" => step, "text" => "hi"},
            ctx.turn
          )

        assert text =~ "Not done: The letter to coder cites no step."
        assert text =~ "Name the step it is about"
      end

      assert Kumbukumbu.letters(ctx.id) == []
    end

    test "is refused, naming the check, with a step malformed", ctx do
      for step <- ["123", "x.8", "123.8.1"] do
        text =
          Letters.call(
            "letter_send",
            %{"to" => "coder", "step" => step, "text" => "hi"},
            ctx.turn
          )

        assert text =~ "Not done: "
        assert text =~ "names the step it is about"
      end
    end

    test "a step given to any other address is refused, naming it", ctx do
      text =
        Letters.call(
          "letter_send",
          %{"to" => "house", "step" => "123.8", "text" => "hi"},
          ctx.turn
        )

      assert text =~ "Not done: step goes only with to: coder"
    end
  end
end
