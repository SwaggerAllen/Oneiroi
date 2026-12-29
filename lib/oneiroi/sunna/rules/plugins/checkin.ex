defmodule Oneiroi.Sunna.Rules.Plugins.Checkin do
  @moduledoc """
  The check-in plugins (sunna/checkins#7, #8) and the two starter
  templates made of them, as ordinary manifests and templates: nothing
  in the scheduler, the queue or the task page names them (#9).

  - `checkin.thread` is held by the platform and takes no turn: it opens
    the day's check-in thread and finishes with it as its result, in the
    slot `thread` (sunna/checkins#8).
  - `checkin.reply` is held by a resident and is one turn of her main
    chat, or her house wake in a thread when its slot `thread` is
    filled (sunna/checkins#7). Held, inactive or not open, it is skipped;
    a done or skipped one refuses a reopen.

  The defaults a check-in's schedule is made with (its template, its
  project, its role and its holds) are here too, beside the templates
  they name, so the Rhythm's form and the conversion read them from one
  place (sunna/checkins#9).
  """

  alias Oneiroi.Sunna.Rules.Plugins.Manifest

  @project "check-ins"
  @resident_template "resident-checkin"
  @house_template "house-checkin"

  # The callback modules, as atoms (the rules name nothing above them).
  @reply_impl :"Elixir.Oneiroi.Sunna.Checkins.Reply"
  @thread_impl :"Elixir.Oneiroi.Seshat.Sheet.Checkins"

  @doc "The check-in manifests."
  @spec manifests() :: [Manifest.t()]
  def manifests do
    [
      %Manifest{
        key: "checkin.thread",
        version: 1,
        plugin: "checkin",
        verbs: ["checkin-thread"],
        artifact: :thread,
        holders: [:platform],
        settings: [
          %{
            name: "name",
            kind: :string,
            bound: 40,
            set_by: [:schedule, :opener],
            absent: :refuse
          },
          %{
            name: "label",
            kind: :string,
            bound: 120,
            set_by: [:schedule, :opener],
            absent: :refuse
          }
        ],
        close: :platform,
        returns: %{reopen: :allowed},
        run: %{turns_to: :platform, turn_bound: 0, owes_finish: false, unwakeable: :wait},
        impl: @thread_impl
      },
      %Manifest{
        key: "checkin.reply",
        version: 1,
        plugin: "checkin",
        verbs: ["checkin-reply"],
        artifact: :none,
        holders: [:resident],
        settings: [
          %{name: "name", kind: :string, bound: 40, set_by: [:schedule, :opener], absent: :omit},
          %{
            name: "label",
            kind: :string,
            bound: 120,
            set_by: [:schedule, :opener],
            absent: :omit
          },
          %{name: "words", kind: :string, bound: 4_000, set_by: [:witness], absent: :default},
          %{name: "parts", kind: :parts, bound: nil, set_by: [:witness], absent: :default}
        ],
        close: :platform,
        # A failed or blocked reply may be reopened, by the task's owner,
        # a witness or her (brain#89); a done or skipped one may not
        # (sunna/checkins#7), nor may a review's return put it back
        # (sunna/queue#32, #46).
        returns: %{
          reopen: {:refused, "a done or skipped check-in reply can't be reopened"},
          reopen_refused_from: ["done", "skipped"],
          retry: :holder
        },
        run: %{turns_to: :main_chat, turn_bound: 1, owes_finish: false, unwakeable: :skip},
        nothing_to_do: true,
        impl: @reply_impl
      }
    ]
  end

  @doc "The starter templates a check-in's schedule names, by name: ordinary household templates."
  @spec templates() :: %{String.t() => %{title: String.t(), layers: list()}}
  def templates do
    %{
      # One layer, one reply, held by the role the schedule fills with
      # the resident whose clock it runs on (sunna/checkins#7).
      @resident_template => %{
        title: "A resident's check-in",
        layers: [[%{name: "Check in", type: "checkin-reply", role: "resident"}]]
      },
      # The thread, then each resident's reply in it, all in one layer
      # (sunna/checkins#8).
      @house_template => %{
        title: "The house's check-in",
        layers: [
          [%{name: "Open the check-in thread", type: "checkin-thread"}],
          [%{name: "Check in", type: "checkin-reply", role: "each-resident", artifact: "thread"}]
        ]
      }
    }
  end

  @doc "The project a check-in's tasks are filed in, and its name."
  @spec project() :: {String.t(), String.t()}
  def project, do: {@project, "Check-ins"}

  @doc """
  What a resident's check-in schedule is made with (sunna/checkins#6,
  #9): its template and project, her as the template's open role, the
  quiet-hours hold on, and the digest hold where its parts carry the
  digest.
  """
  @spec resident_schedule(String.t(), [String.t()] | nil) :: map()
  def resident_schedule(resident_id, parts) do
    %{
      template: @resident_template,
      project: @project,
      roles: %{"resident" => "resident:" <> resident_id},
      holds: ["quiet_hours"] ++ if("digest" in (parts || []), do: ["digest"], else: [])
    }
  end

  @doc "What a house check-in's schedule is made with: its template and project, no role and no hold."
  @spec house_schedule() :: map()
  def house_schedule, do: %{template: @house_template, project: @project, roles: %{}, holds: []}
end
