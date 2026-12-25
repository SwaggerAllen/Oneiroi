defmodule Oneiroi.Sunna.Wake.AnswerKinds do
  @moduledoc """
  An answer's kind as her letters name it (kumbukumbu#141, #143). In the
  parent rather than in questions because the wakes (a task's late
  answer) and the work line (the answers waiting for a run, sunna#187)
  name the kinds too, and the questions subsystem depends on both.
  """
  @kinds %{
    "research" => "research",
    "oracle" => "oracle question",
    "external" => "external source",
    "digest" => "digest"
  }

  @doc "An answer's kind as her letters name it (kumbukumbu#141, #143): research, oracle question, external source or digest."
  def kind_name(kind), do: Map.fetch!(@kinds, kind)
end
