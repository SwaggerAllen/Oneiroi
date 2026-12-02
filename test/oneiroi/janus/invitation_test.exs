defmodule Oneiroi.Janus.InvitationTest do
  @moduledoc """
  Her invitation (janus#95): once the fork is made and her picks are
  done, a housemate she has not invited means one wake to invite judges;
  nobody left to invite means none. Her tools show the step.
  """
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Successions

  defp invitation_wakes(id) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Janus.WakeWorker" and
              fragment("? @> ?", j.args, ^%{"for" => "invitation", "of" => id}),
          select: j.args
        )
      )
    end)
  end

  test "her picks done with a housemate not invited wakes her once to invite judges" do
    ctx = Succession.at(:pooled)

    {:ok, o} = Janus.workspace(ctx.id, ctx.lily.actor)
    assert %{step: "invitation", uninvited: ["Scarlett"]} = Enum.at(o.steps, 1)

    :ok = Janus.finish_step(ctx.id, "pool", nil, ctx.lily.actor)

    assert [%{"resident_id" => id, "note" => note}] = invitation_wakes(ctx.id)
    assert id == ctx.id
    assert note =~ "Step: the invitation"
    assert note =~ "Scarlett is in your house and not invited to judge"
    assert Successions.still?(ctx.id, "invitation")

    # Once an episode: her picks said done again wakes nobody.
    assert {:error, %{kind: :janus_already_answered}} =
             Janus.finish_step(ctx.id, "pool", nil, ctx.lily.actor)

    assert length(invitation_wakes(ctx.id)) == 1

    # Invited before the wake runs, it no longer stands.
    :ok = Janus.invite_judge(ctx.id, "Scarlett", ctx.lily.actor)
    refute Successions.still?(ctx.id, "invitation")
    {:ok, o} = Janus.workspace(ctx.id, ctx.lily.actor)
    assert %{step: "invitation", uninvited: []} = Enum.at(o.steps, 1)
  end

  test "with everyone in the house invited, or nobody else in it, no wake" do
    ctx = Succession.at(:pooled)
    :ok = Janus.invite_judge(ctx.id, "Scarlett", ctx.lily.actor)
    :ok = Janus.finish_step(ctx.id, "pool", nil, ctx.lily.actor)
    assert invitation_wakes(ctx.id) == []

    solo = Succession.at(:pooled, solo: true, finish_pool: true)
    assert invitation_wakes(solo.id) == []
  end
end
