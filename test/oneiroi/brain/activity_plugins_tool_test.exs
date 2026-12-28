defmodule Oneiroi.Brain.ActivityPluginsToolTest do
  @moduledoc """
  Her queue tools read the household's activity plugins (brain/queue#3):
  `queue` (action: `activity_plugins`), each with its manifest and
  whether it is enabled here or conditional and what it still needs; no
  tool of hers enables or disables one.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Toolkit.Action
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Tools.Verbs
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    Fixtures.agreed!(lily.id, witness.id)
    andrew = Actor.new(:witness, witness.id)
    {:ok, key} = Kumbukumbu.main_session(lily.id, witness.id, andrew)

    turn = %{
      resident_id: lily.id,
      session_key: key,
      turn_ref: "t-plugins",
      started_at: Clock.now(),
      resident: Actor.new(:resident, lily.id, "fake/model")
    }

    %{turn: turn}
  end

  test "she reads the activity plugins, built-ins enabled and the conditional one's needs named",
       ctx do
    {text, _} = Tools.execute("queue", Jason.encode!(%{action: "activity_plugins"}), ctx.turn)

    assert text =~ "queue.send@1 (queue): enabled (built in)."
    assert text =~ "external action send"

    assert text =~
             "queue.implement@1 (queue): enabled (built in). Verbs implement; artifact pr; held by coder"

    assert text =~
             "testkit.pass@1 (testkit): conditional: still needs the subscription to the community list; the mask."

    # Her tools read them; enabling is the witness's act on the app.
    assert %{family: "queue", action: "activity_plugins", runner: :deny} =
             Action.handler("activity_plugin_list")

    refute Enum.any?(
             Action.all(),
             &(&1.action in ~w(plugin_enable plugin_disable activity_plugin_enable))
           )
  end

  test "under verbs the read is list activity-plugins and the gate act change_gate (brain/queue#3)" do
    assert {:ok, %{key: "activity_plugin_list"}, %{}} =
             Verbs.translate("list", %{"kind" => "activity-plugins"})

    assert {:ok, %{key: "queue_gate"}, old} =
             Verbs.translate("change_gate", %{
               "target" => "task/12",
               "change" => "drop",
               "review" => "12.3",
               "note" => "trivial"
             })

    assert old == %{"task" => 12, "change" => "drop", "review" => "12.3", "note" => "trivial"}

    # On a template, named by its address; its steps by position.
    assert {:ok, %{key: "queue_gate"}, on_template} =
             Verbs.translate("change_gate", %{
               "target" => "template/influencer-day",
               "change" => "add",
               "guards" => "3.1",
               "note" => "his eyes first"
             })

    assert on_template == %{
             "template" => "influencer-day",
             "change" => "add",
             "guards" => "3.1",
             "note" => "his eyes first"
           }

    assert Verbs.spell("queue_gate", %{
             "template" => "influencer-day",
             "change" => "drop",
             "review" => "2.1",
             "note" => "n"
           }) =~ ~s(target: "template/influencer-day")

    assert {:refused, refusal} =
             Verbs.translate("change_gate", %{
               "target" => "step/12.3",
               "change" => "drop",
               "note" => "n"
             })

    assert refusal =~ "change_gate takes target as: task/<n>; template/<name>."

    assert Verbs.spell("queue_gate", %{
             "task" => 12,
             "change" => "add",
             "guards" => "12.4",
             "note" => "n"
           }) =~ "change_gate("

    assert Verbs.spell("activity_plugin_list", %{}) =~ ~s(list(kind: "activity-plugins")
  end
end
