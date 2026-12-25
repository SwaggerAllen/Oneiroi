defmodule Oneiroi.Sunna.Events.Errors do
  @moduledoc """
  The error kinds this subsystem builds (conventions §8): each kind, its
  meaning and its remedy, declared to its system through the facade's
  `errors/0` registry (apsu#93).
  """

  @doc "Every error kind this subsystem builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:sunna_claude_code_alias_retired,
       "claude-code:<id> named her coder until its deprecation window closed; her coder is coder:<id> now (sunna#217)",
       remedy: "name her coder as coder:<her id>"}
    ]
  end
end
