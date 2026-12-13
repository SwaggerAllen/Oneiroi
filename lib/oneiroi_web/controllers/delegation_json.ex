defmodule OneiroiWeb.DelegationJSON do
  @moduledoc "A secondary's run on the wire (sunna#218): registration's answer and each refusal's status."

  @conflicts ~w(kumbukumbu_lease_unknown kumbukumbu_lease_stale sunna_step_not_bound
                sunna_step_wrong_session sunna_no_secondary sunna_secondary_limited
                sunna_worktree_busy sunna_delegation_at_capacity)a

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
end
