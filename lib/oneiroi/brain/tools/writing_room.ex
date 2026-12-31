defmodule Oneiroi.Brain.Tools.WritingRoom do
  @moduledoc """
  What a writing room may write (dioscuri#23): a room's call runs every
  action the registry marks as a read, and a write only when it is on
  this list, written out action by action, so a write added to the
  registry is refused in a room until somebody adds it here. `presence`
  `read` has a reading name and is marked a write, since it records the
  reading a stage needs; it is not on the list, since the stage it serves
  is refused here. The runtime applies it in the listing and in the call
  (`Oneiroi.Brain.Tools.Runtime`), under either grammar.
  """

  @allowed %{
    "book" => ~w(unread),
    "bookmark" => ~w(accept add citation_restore citation_revoke decline extend weigh),
    "commitment" => ~w(keep make release),
    "digest" => ~w(ask),
    "document" => ~w(adopt archive classify edit move remove write),
    "habit" => ~w(cite define revise),
    "intention" => ~w(close record),
    "journal" => ~w(add done),
    "judgement" =>
      ~w(dispute_check dispute_settle figure_increment position_replace position_take prediction_log),
    "letter" => ~w(send self_letter_write notify_witness),
    "memory" =>
      ~w(citation_attach citation_migration_answer classification_answer disclosure_review domain_recategorize domain_tag feedback keepsake_note keepsake_register record_classify report report_answer report_effect report_found tag_apply tag_propose splat_default),
    "noun" => ~w(record),
    "oracle" => ~w(ask),
    "research" => ~w(ask),
    "rounds" => ~w(extend),
    "scene" => ~w(write),
    "schedule" => ~w(free_time_once free_time_plan free_time_set),
    "seed" => ~w(cite graduate plant wilt),
    "soul" => ~w(cite revision_add revision_accept revision_decline),
    "source" => ~w(external_add external_fetch),
    "state" => ~w(clear set),
    "writing" => ~w(discuss)
  }

  @doc "The writes a room may run, as `{family, action}`."
  @spec allowed() :: [{String.t(), String.t()}]
  def allowed, do: for({family, actions} <- @allowed, action <- actions, do: {family, action})

  @doc "Whether a room refuses an action, given the registry's kind for it."
  @spec refused?(%{family: String.t(), action: String.t()}, :read | :write) :: boolean()
  def refused?(_action, :read), do: false

  def refused?(%{family: family, action: action}, _write),
    do: action not in Map.get(@allowed, family, [])

  @doc "The refusal a room's call meets, naming the action."
  @spec refusal(%{family: String.t(), action: String.t()}) :: String.t()
  def refusal(%{family: family, action: action}),
    do:
      "this is a writing room, and #{family} (action: #{inspect(action)}) is not done from here. Do it from the Oneiroi chat."
end
