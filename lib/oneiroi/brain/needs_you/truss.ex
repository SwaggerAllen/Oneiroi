defmodule Oneiroi.Brain.NeedsYou.Truss do
  @moduledoc """
  Her coder's permission prompts on her witness's bell (truss#6): each
  prompt still waiting on him is an entry of its own, primary or
  secondary, with Allow and Deny, standing until he answers it, it is
  answered at the machine, or it expires. It rings once, when it first
  stands (`Oneiroi.Truss`, through Gaia's push).

  The daemon offline with a letter held and a wake that found the wrong
  target (`truss_offline`, `truss_wrong_target`) are declared here and
  come with the wakes (truss#5).
  """
  @behaviour Oneiroi.Brain.NeedsYou.Source

  alias Oneiroi.Brain.NeedsYou.Entry
  alias Oneiroi.Truss

  @impl true
  def stages,
    do: [
      %{kind: "coder_permission", screen: "bell"},
      %{kind: "truss_offline", screen: "settings"},
      %{kind: "truss_wrong_target", screen: "settings"}
    ]

  @impl true
  def entries(resident_id) do
    for p <- Truss.waiting_prompts(resident_id) do
      %Entry{
        kind: "coder_permission",
        ref: p.request_id,
        since: p.requested_at,
        screen: "bell",
        about: %{
          request_id: p.request_id,
          step: step(p),
          role: p.role,
          runtime: p.runtime,
          tool: p.tool,
          summary: p.summary,
          delegation_id: p.delegation_id,
          expires_at: p.expires_at
        }
      }
    end
  end

  defp step(%{task: task, act: act}) when is_integer(task) and is_integer(act),
    do: "#{task}.#{act}"

  defp step(_prompt), do: nil
end
