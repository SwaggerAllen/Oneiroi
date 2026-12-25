defmodule Oneiroi.Seshat.Sources do
  @moduledoc """
  What comes from outside or is asked of the reader: the oracle, research,
  digests, external copies, the reader and her reading library
  (`systems/seshat/sources.md`). A nested boundary of Seshat's (plan 3.7):
  this module only declares it.
  """

  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.Seshat.Citations,
      Oneiroi.Seshat.Library,
      Oneiroi.SimaQian
    ],
    exports: [
      BookHistoryWorker,
      Books,
      Digests,
      ExternalCopy,
      Externals,
      Oracles,
      Researches
    ]
end
