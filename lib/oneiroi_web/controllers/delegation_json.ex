defmodule OneiroiWeb.DelegationJSON do
  @moduledoc """
  A secondary's run on the wire (sunna#218): registration's answer, the
  end's answer and each refusal's status, with the schemas of both
  answers (apsu#45, apsu#49).
  """

  alias OpenApiSpex.Schema

  @conflicts ~w(kumbukumbu_lease_unknown kumbukumbu_lease_stale sunna_step_not_bound
                sunna_step_wrong_session sunna_no_secondary sunna_secondary_limited
                sunna_worktree_busy sunna_delegation_at_capacity)a

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas,
    do: %{"DelegationRegistered" => registered_schema(), "DelegationEnded" => ended_schema()}

  @doc "Registration's 201 body."
  @spec registered(map()) :: map()
  def registered(r),
    do:
      Map.take(r, [
        :delegation_id,
        :runtime,
        :step,
        :turn_ref,
        :session_key,
        :cap,
        :running,
        :fallback
      ])

  @doc "The status a refusal of `kind` answers with: 409 for a check that fired, 404 for an unknown run, else 422."
  @spec status(atom()) :: 404 | 409 | 422
  def status(kind) when kind in @conflicts, do: 409
  def status(:kumbukumbu_no_such_delegation), do: 404
  def status(_kind), do: 422

  defp registered_schema do
    %Schema{
      title: "DelegationRegistered",
      description:
        "A secondary's run registered (sunna#218): its id, the runtime it runs on, the step, the delegating turn and conversation, and her cap, runs going (this one counted) and fallback switch.",
      type: :object,
      additionalProperties: false,
      required: ~w(delegation_id runtime step turn_ref session_key cap running fallback)a,
      properties: %{
        delegation_id: %Schema{type: :string},
        runtime: %Schema{type: :string},
        step: %Schema{type: :string},
        turn_ref: %Schema{type: :string},
        session_key: %Schema{type: :string},
        cap: %Schema{type: :integer},
        running: %Schema{type: :integer},
        fallback: %Schema{type: :boolean}
      }
    }
  end

  defp ended_schema do
    %Schema{
      title: "DelegationEnded",
      description:
        "A secondary's run ended (sunna#218), the first end's answer on a repeat: its outcome, her fallback switch and the late letter's fate, `none` while the delegating turn is open, else `sent`, `held` (its binding ended) or `bell` (the step's binding is gone).",
      type: :object,
      additionalProperties: false,
      required: ~w(delegation_id outcome fallback letter)a,
      properties: %{
        delegation_id: %Schema{type: :string},
        outcome: %Schema{type: :string, enum: ~w(done failed limited)},
        fallback: %Schema{type: :boolean},
        letter: %Schema{type: :string, enum: ~w(none sent held bell)}
      }
    }
  end
end
