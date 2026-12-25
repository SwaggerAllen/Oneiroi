defmodule Oneiroi.Brain.Toolkit do
  @moduledoc """
  The kit tool families are written against (`systems/brain/toolkit.md`):
  argument reads, the shared phrasing, the answer's units and pages, the
  spec struct, the action table and its structural check, the reach and
  read-access rules, the cut and the citable table. This module is the
  subsystem's boundary.
  """
  use Boundary,
    deps: [
      Oneiroi.Brain.Error,
      Oneiroi.Brain,
      Oneiroi.AgathosDaimon,
      Oneiroi.Ethos,
      Oneiroi.Eunomia,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Kvasir,
      Oneiroi.Seshat,
      Oneiroi.SimaQian,
      Oneiroi.Sunna
    ],
    exports: [
      Action,
      Args,
      Citable,
      Common,
      Cut,
      Delivery,
      Page,
      ReachCapture,
      ReachContext,
      ReadAccess,
      Spec,
      Structure,
      Uses
    ]

  use Oneiroi.Subsystem, system: :brain, slug: :toolkit

  # What this subsystem declares to the system's registries (apsu#93),
  # gathered by Oneiroi.Brain's own callbacks.

  @doc false
  def config,
    do: [
      {:tool_result_chars, "BRAIN_TOOL_RESULT_CHARS",
       cast: :integer,
       default: "16000",
       tag: :bound,
       usage:
         "the most characters any one tool call answers, wherever it runs (a turn, compaction, MCP): past it a read answers a page at a time, each page naming the call that reads on (brain#139), and a pager keeps its pages within it; about 4,000 tokens, room for a library page; a bound, not measured. Unbounded, one search answered 2.4M characters and a turn asked a model for 1.9M tokens (2026-11-03)"}
    ]
end
