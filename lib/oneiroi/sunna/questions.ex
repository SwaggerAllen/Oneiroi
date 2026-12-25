defmodule Oneiroi.Sunna.Questions do
  @moduledoc """
  Questions on a step (systems/sunna/questions.md): their routing, answers and rests, listens and late answers.
  """
  use Boundary,
    deps: [
      Oneiroi.Sunna,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Sunna.Coder,
      Oneiroi.Sunna.Queue,
      Oneiroi.Sunna.Wakes
    ],
    exports: [LateAnswers, Listens, Routes]
end
