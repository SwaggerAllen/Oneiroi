defmodule Oneiroi.Seshat.MemoryReports.Commands do
  @moduledoc "The memory door's commands (seshat#134 to #141); `id` is the resident's id."

  defmodule MoveMemoryEffect do
    use Oneiroi.Command, fields: [:id, :number, :move, :request, :effect]
  end

  defmodule FileMemory do
    # A filing whose checks have run (`Oneiroi.Seshat.MemoryReports`): the
    # aggregate keeps who may file what, one filing per key, and numbers it.
    use Oneiroi.Command,
      fields: [
        :id,
        :key,
        :effect,
        :kind,
        :subject,
        :record_kind,
        :how,
        :base,
        :version,
        :old,
        :new,
        :reason,
        :other,
        :account,
        :what,
        :looked,
        :found,
        :report,
        :notice_to
      ]
  end

  defmodule ProposeMemoryCorrection do
    use Oneiroi.Command,
      fields: [
        :id,
        :subject,
        :record_kind,
        :how,
        :base,
        :old,
        :new,
        :reason,
        :other,
        :account
      ]
  end

  defmodule AcceptMemoryProposal do
    # Her acceptance lands his correction (seshat#137): the filing it makes.
    use Oneiroi.Command,
      fields: [:id, :number, :key, :version, :report, :effect]
  end

  defmodule DeclineMemoryProposal do
    use Oneiroi.Command, fields: [:id, :number], decision: true
  end

  defmodule ChangeMemoryConsent do
    use Oneiroi.Command,
      decision: true,
      fields: [
        :id,
        :number,
        :decision,
        :owner,
        :revision,
        :body,
        :request,
        :showing_before,
        :showing,
        :expected
      ]
  end

  defmodule OpenMemoryNotice do
    use Oneiroi.Command, fields: [:id, :notice]
  end

  defmodule NoticeWitnessWrite do
    use Oneiroi.Command, fields: [:id, :path, :hash]
  end
end
