defmodule Oneiroi.Sunna.Coder.Bells do
  @moduledoc """
  What her coder owes her witness's bell (sunna#218, #219), the queue's
  seven kinds, each standing until its condition clears:

  - `coder_limit`: one a settlement of her primary's limit, naming the
    steps it blocked and those it could not; it stands while a step it
    blocked is still blocked by that turn, else a day;
  - `secondary_limited`: her secondary at its limit, while it is;
  - `secondary_reset`: her secondary's reset came and it was cleared, a day;
  - `limit_reset_due`: a step blocked by her primary's limit whose reset
    has passed, while it stays blocked (nothing unblocks it but a move);
  - `binding_ended`: a step whose bound conversation ended, while it is
    still ended (a limit block says the block instead);
  - `delegation_orphaned`: a run that ended after its step's binding was
    gone, a day;
  - `work_check_disagreed`: her line's check rested over a ready step of
    her coder's that the house shows as waiting on her (sunna#224), one a
    step a day, a day.

  Each entry is `%{kind, ref, since, screen, about}`; the push goes once
  per kind and ref (brain#77), so a ref is the occurrence's own.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.Store.Queue, as: S

  @day 86_400

  @doc "Her coder's bell entries, oldest first."
  @spec entries(String.t()) :: [map()]
  def entries(resident_id) do
    now = Clock.now()
    steps = steps(resident_id)

    (limits(resident_id, steps, now) ++
       secondaries(resident_id, now) ++
       resets_due(steps, now) ++
       ended(steps) ++
       orphaned(resident_id, now) ++
       disagreed(resident_id, now) ++
       superseded(resident_id, now))
    |> Enum.sort_by(& &1.since, DateTime)
  end

  @doc "The kinds and the screen each opens."
  @spec stages() :: [%{kind: String.t(), screen: String.t()}]
  def stages,
    do: [
      %{kind: "coder_limit", screen: "queue"},
      %{kind: "secondary_limited", screen: "settings"},
      %{kind: "secondary_reset", screen: "settings"},
      %{kind: "limit_reset_due", screen: "queue"},
      %{kind: "binding_ended", screen: "queue"},
      %{kind: "delegation_orphaned", screen: "queue"},
      %{kind: "work_check_disagreed", screen: "queue"},
      %{kind: "coder_superseded", screen: "queue"}
    ]

  # Her coder's steps blocked or bound, across her households: a read of
  # her own rows by name.
  defp steps(resident_id) do
    coder = Rules.assignee_print(Rules.assignee_coder(resident_id))

    Scope.platform(fn ->
      Repo.all(
        from(a in S.Activity,
          where:
            a.assignee == ^coder and
              (a.status == "blocked" or a.binding_state == "ended"),
          select: %{
            household_id: a.household_id,
            task: a.task,
            act: a.act_id,
            status: a.status,
            source: a.block_source,
            binding_state: a.binding_state,
            title: a.binding_title,
            since: a.binding_since,
            updated_at: a.updated_at
          }
        )
      )
    end)
  end

  defp notices(resident_id, kind) do
    Scope.resident(resident_id, fn ->
      Repo.all(
        from(n in Store.CoderNotice,
          where: n.resident_id == ^resident_id and n.kind == ^kind,
          order_by: n.since
        )
      )
    end)
  end

  defp superseded(resident_id, now) do
    for n <- notices(resident_id, "coder_superseded"), fresh?(n.since, now) do
      entry("coder_superseded", n.ref, n.since, "queue", %{
        old_titles: n.about["old_titles"] || [],
        new_title: n.about["new_title"],
        steps: n.about["steps"] || []
      })
    end
  end

  defp limits(resident_id, steps, now) do
    for n <- notices(resident_id, "coder_limit"),
        standing?(n, steps, now) do
      entry("coder_limit", n.ref, n.since, "queue", %{
        runtime: n.about["runtime"],
        turn_ref: n.about["turn_ref"],
        reset: n.about["reset"],
        blocked: n.about["blocked"] || [],
        refused: n.about["refused"] || []
      })
    end
  end

  defp standing?(n, steps, now) do
    turn = n.about["turn_ref"]

    Enum.any?(steps, &(&1.status == "blocked" and limit_turn(&1) == turn)) or
      fresh?(n.since, now)
  end

  defp secondaries(resident_id, now) do
    for l <- AgathosDaimon.coder_limits(resident_id), shown = secondary(l, now), do: shown
  end

  defp secondary(%{cleared_at: nil} = l, _now),
    do:
      entry("secondary_limited", "#{l.runtime}@#{iso(l.since)}", l.since, "settings", %{
        runtime: l.runtime,
        step: l.act,
        reset: iso(l.reset)
      })

  defp secondary(%{cleared_reason: "reset", cleared_at: at} = l, now) do
    if fresh?(at, now),
      do:
        entry("secondary_reset", "#{l.runtime}@#{iso(at)}", at, "settings", %{runtime: l.runtime})
  end

  defp secondary(_l, _now), do: nil

  defp resets_due(steps, now) do
    for s <- steps,
        s.status == "blocked",
        %{"kind" => "limit", "reset" => reset} = source <- [s.source],
        {:ok, at, _} <- [DateTime.from_iso8601(reset || "")],
        DateTime.compare(at, now) != :gt do
      entry("limit_reset_due", "#{s.act}@#{reset}", at, "queue", %{
        step: s.act,
        task: s.task,
        runtime: source["runtime"],
        reset: reset
      })
    end
  end

  defp ended(steps) do
    for s <- steps,
        s.binding_state == "ended",
        not (s.status == "blocked" and limit_turn(s) != nil) do
      entry("binding_ended", "#{s.act}@#{iso(s.since)}", s.since || s.updated_at, "queue", %{
        step: s.act,
        task: s.task,
        title: s.title
      })
    end
  end

  defp orphaned(resident_id, now) do
    for n <- notices(resident_id, "delegation_orphaned"), fresh?(n.since, now) do
      entry("delegation_orphaned", n.ref, n.since, "queue", %{
        step: n.about["step"],
        delegation_id: n.about["delegation_id"],
        outcome: n.about["outcome"]
      })
    end
  end

  defp disagreed(resident_id, now) do
    for n <- notices(resident_id, "work_check_disagreed"), fresh?(n.since, now) do
      entry("work_check_disagreed", n.ref, n.since, "queue", %{
        step: n.about["step"],
        rest: n.about["rest"]
      })
    end
  end

  defp limit_turn(%{source: %{"kind" => "limit", "turn_ref" => turn}}), do: turn
  defp limit_turn(_step), do: nil

  defp fresh?(%DateTime{} = at, now), do: DateTime.diff(now, at) < @day
  defp fresh?(_at, _now), do: false

  defp iso(%DateTime{} = at), do: DateTime.to_iso8601(at)
  defp iso(_none), do: nil

  defp entry(kind, ref, since, screen, about),
    do: %{kind: kind, ref: ref, since: since, screen: screen, about: about}
end
