defmodule Oneiroi.Brain.Tools.Spec do
  @moduledoc """
  One tool, said once (brain#136): the definition the model receives
  (name, description, parameters, required) and every rule the platform
  keeps about the tool, which were lists kept apart from it until each
  could drift from the others.

  - `kind`: `:read` runs for real in a trial; `:write` is answered as on
    success and never run there (eunomia#10, brain#40). Every tool is
    one or the other; when in doubt a tool is a write.
  - `holds`: `:house`, out of reach while no agreement is in force
    (agathos-daimon#51); `:letters`, out of reach until she is admitted
    (agathos-daimon#46). `nil` is never held.
  - `night`: the night passes' own (brain#91), offered only in a
    housekeeping turn.
  - `triage`: `:only`, the triage resident's alone (gaia#20); `:never`,
    everyone's but hers (brain#70).
  - `reach`: `:succession`, in reach only while a succession needs it
    (brain#125).
  - `audience`: who the words a call carries reach, asked before it
    acts (kumbukumbu#80): `:house`, `:letter`, `:correspondent`,
    `:publication` or `:researcher`; `nil` is the dyad's.
  - `needs_turn`: over MCP, refused when no turn is open
    (kumbukumbu#41).
  - `switch`: the contract switch that governs it (agathos-daimon#34),
    the key `Oneiroi.AgathosDaimon.Switches` lists the tool under.
  """

  @enforce_keys [:name, :description, :params, :required, :kind]
  defstruct [
    :name,
    :description,
    :params,
    :required,
    :kind,
    holds: nil,
    night: false,
    triage: nil,
    reach: nil,
    audience: nil,
    needs_turn: false,
    switch: nil
  ]

  @type t :: %__MODULE__{
          name: String.t(),
          description: String.t(),
          params: map(),
          required: [atom()],
          kind: :read | :write,
          holds: nil | :house | :letters,
          night: boolean(),
          triage: nil | :only | :never,
          reach: nil | :succession,
          audience: nil | :house | :letter | :correspondent | :publication | :researcher,
          needs_turn: boolean(),
          switch: String.t() | nil
        }

  @doc "A spec: the definition's four parts and the rules, as keywords."
  @spec new(String.t(), String.t(), map(), [atom()], keyword()) :: t()
  def new(name, description, params, required, rules) do
    struct!(
      __MODULE__,
      [name: name, description: description, params: params, required: required] ++ rules
    )
  end

  @doc "The definition the model receives: OpenAI-shaped, exactly as the request carries it."
  @spec definition(t()) :: map()
  def definition(%__MODULE__{} = spec) do
    %{
      type: "function",
      function: %{
        name: spec.name,
        description: spec.description,
        parameters: %{type: "object", properties: offered(spec), required: spec.required}
      }
    }
  end

  # A read with no `from` of its own is paged past the bound by one
  # (brain#139), so it is offered among its parameters: the call a cut
  # names is one its schema takes (brain#168).
  defp offered(%__MODULE__{kind: :read, params: params}) when not is_map_key(params, :from),
    do: Map.put(params, :from, %{type: "integer", minimum: 0})

  defp offered(%__MODULE__{params: params}), do: params
end
