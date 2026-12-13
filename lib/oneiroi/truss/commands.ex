defmodule Oneiroi.Truss.Commands do
  @moduledoc "The permission aggregate's commands; `id` is the request's id."

  defmodule RequestPermission do
    use Oneiroi.Command,
      fields: [
        :id,
        :account_id,
        :resident_id,
        :slug,
        :runtime,
        :tool,
        :summary,
        :role,
        :session_key,
        :turn_ref,
        :delegation_id,
        :household,
        :task,
        :act,
        :nonce_hash
      ]
  end

  defmodule AnswerPermission do
    use Oneiroi.Command, fields: [:id, :decision, :answered_by, :reason]
  end

  defmodule SettlePermission do
    use Oneiroi.Command, fields: [:id, :outcome]
  end
end
