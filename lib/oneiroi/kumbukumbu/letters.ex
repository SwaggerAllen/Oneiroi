defmodule Oneiroi.Kumbukumbu.Letters do
  @moduledoc """
  The letters subsystem's boundary (`systems/kumbukumbu/letters.md`):
  envelopes, reacts and work runs' letters. Its events ride the memory
  and conversation streams, in the parent's event namespace.
  """
  use Boundary,
    deps: [
      Oneiroi.Kumbukumbu
    ],
    exports: [
      LetterEnvelopes,
      Projectors.Reacts,
      ReactRules,
      Reacts,
      ReactsRouter
    ]
end
