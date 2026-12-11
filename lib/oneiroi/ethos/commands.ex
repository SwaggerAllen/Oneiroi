defmodule Oneiroi.Ethos.Commands do
  @moduledoc "The character aggregate's commands (spec §6.17)."

  # `origin` is the turn in flight (ethos#25), `%{"session", "turn"}`, or nil.
  defmodule PlantSeed do
    use Oneiroi.Command, fields: [:id, :number, :text, :origin]
  end

  defmodule WiltSeed do
    use Oneiroi.Command, fields: [:id, :number]
  end

  defmodule GraduateSeed do
    # `required` is how many distinct days of citations a seed needs
    # before it may become a habit, read from the setting at the command
    # edge so the aggregate stays pure.
    # `door` is a portrait's way in (ethos#24): `days`, `conversation_for`
    # or `witness`; the last two are checked at the edge against the turn
    # they cite, and the aggregate lets them past the day count.
    use Oneiroi.Command,
      decision: true,
      fields: [:id, :number, :to_kind, :to_id, :required, :door]
  end

  # A citation may carry its movement (P34 under P38): what the cited
  # moment changed, as `stance`, `intention` and `resume`, string-keyed.
  defmodule CiteSeed do
    use Oneiroi.Command, fields: [:id, :number, :target_kind, :target_id, :movement, :moment_day]
  end

  defmodule DefineHabit do
    use Oneiroi.Command,
      fields: [:id, :number, :name, :trigger, :stance, :seed_number],
      bounds: [name: 120]
  end

  defmodule ChangeHabit do
    use Oneiroi.Command,
      fields: [:id, :number, :name, :trigger, :stance],
      bounds: [name: 120]
  end

  defmodule AffirmHabit do
    use Oneiroi.Command, decision: true, fields: [:id, :number]
  end

  defmodule CiteHabit do
    use Oneiroi.Command, fields: [:id, :number, :target_kind, :target_id, :movement]
  end

  defmodule CiteSoulLine do
    use Oneiroi.Command, fields: [:id, :number, :target_kind, :target_id, :movement]
  end

  # Commitments (spec §3.1, P19): a promise to a person, the self that
  # keeps its word; numbered by the resident aggregate like the rest.
  defmodule MakeCommitment do
    use Oneiroi.Command, fields: [:id, :number, :to, :text]
  end

  defmodule KeepCommitment do
    use Oneiroi.Command, decision: true, fields: [:id, :number]
  end

  defmodule ReleaseCommitment do
    use Oneiroi.Command, decision: true, fields: [:id, :number]
  end

  # Change intentions (ethos#26): the target resolved at the edge before
  # the number is minted; closed once, by her, as acted or dropped.
  defmodule RecordIntention do
    use Oneiroi.Command, fields: [:id, :number, :text, :target_kind, :target_id, :origin]
  end

  defmodule ActIntention do
    use Oneiroi.Command, fields: [:id, :number, :acted_kind, :acted_id, :note]
  end

  defmodule DropIntention do
    use Oneiroi.Command, decision: true, fields: [:id, :number]
  end

  defmodule TakeBaseline do
    # `interval_days` travels on the command so the freshness rule is pure.
    use Oneiroi.Command, fields: [:id, :habits, :spread, :breadth, :interval_days]
  end
end
