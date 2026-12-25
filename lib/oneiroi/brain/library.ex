defmodule Oneiroi.Brain.Library do
  @moduledoc """
  Her tools for the library, her documents, books, letters, the
  household's shelf and threads, the reacts and the platform's source
  (`systems/brain/library.md`). This module is the subsystem's boundary.
  """
  use Boundary,
    deps: [
      Oneiroi.Brain,
      Oneiroi.Brain.Bookmarks,
      Oneiroi.Brain.Queue,
      Oneiroi.Brain.Tools,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.SimaQian,
      Oneiroi.Sunna,
      Oneiroi.Xenia
    ],
    exports: [
      Introspection,
      Letters,
      Reactions
    ]
end
