defmodule Oneiroi.Sunna.Rules.Plugins.Influencer do
  @moduledoc """
  The `influencer` plugin (xenia#26 to #31, brain/bookmarks#3): presence on
  Substack as three activities of one task bound to one resident.

  - `influencer.pass`, held only by the bound resident, draws the day's pass
    in its opening, reads and stages; its artifact the day's page;
  - `influencer.review`, a record over the witness's per-interaction
    decisions, which he makes in the ledger as himself; held in the queue
    by the platform from its task's opening, which runs it and approves it
    when the day's decisions close; the gate in front of the delivery,
    droppable by him alone (xenia#29);
  - `influencer.deliver`, held in the queue by the platform from its
    task's opening, the reader acting on it from his machine as `hands`;
    gated, destination `substack`, action `send`.

  A template names the witness for the review and the delivery (their
  `holders`); the platform holds both from the task's opening, since
  their runs are its own (sunna/work#10).

  Pure data: the callbacks are `Oneiroi.Xenia.Influencer`'s, named as an atom.
  """

  alias Oneiroi.Sunna.Rules.Plugins.Manifest

  @impl_module :"Elixir.Oneiroi.Xenia.Influencer"

  @preconditions [
    %{
      key: "subscription",
      words:
        "his Substack handle is subscribed to the community list influencer reads, attested by him"
    },
    %{key: "mask", words: "the mask is filled in, attested by him"},
    %{key: "follows", words: "a verified fetch of the follow list has succeeded"}
  ]

  # Under the plugin's root, `work/influencer/` (sunna/queue#39): her
  # standing notes at the root, the task's own file in its folder.
  @state_files [
    %{
      name: "state.md",
      scope: :root,
      fields: ["voices", "register"],
      initial: "---\nvoices: \nregister: \n---\nHer standing notes for influencer.\n",
      opening_fields: []
    },
    %{
      name: "state.md",
      scope: :task,
      fields: ["day", "pass", "reading"],
      initial: "---\nday: \npass: \nreading: \n---\nThe day's pass.\n",
      opening_fields: ["day", "pass"]
    }
  ]

  @pass_variables [
    %{name: "day", source: {:read, "day"}, budget: 16, absent: "(no day drawn)"},
    %{name: "pass", source: {:read, "pass"}, budget: 12, absent: "(no pass)"},
    %{name: "cap", source: {:read, "cap"}, budget: 8, absent: "0"},
    %{name: "items", source: {:read, "items"}, budget: 24_000, absent: "(nothing to read)"},
    %{name: "revisions", source: {:read, "revisions"}, budget: 8_000, absent: "(none)"},
    %{name: "turns", source: {:read, "turns"}, budget: 4, absent: "1"}
  ]

  @pass_done {:refused,
              "a done influencer.pass is not reopened: its day cannot be drawn twice (xenia#30)"}
  @review_done {:refused,
                "a done influencer.review is not reopened: it would reopen his decisions (xenia#30)"}

  # The drop sheet's words for the review in front of the delivery
  # (xenia#29), shown before Save may be pressed.
  @drop_words "Dropping this review removes the wait for the whole day to be decided, not his " <>
                "approval: each interaction still goes out under his name only once he has " <>
                "approved it himself, one by one, on the delivery step. Sending without his " <>
                "approval of each is not offered."

  @doc "Influencer's manifests."
  @spec manifests() :: [Manifest.t()]
  def manifests do
    [
      m("influencer.pass", "influencer-pass",
        artifact: :folder,
        holders: [:resident],
        guidance: "presence_pass",
        variables: @pass_variables,
        close: :platform,
        returns: %{reopen: @pass_done},
        state_files: @state_files,
        opening: true,
        run_folder: true,
        # SUNNA_PRESENCE_TURNS' default, its bound (xenia#30).
        run: %{turns_to: :line, turn_bound: 4, owes_finish: false, unwakeable: :wait}
      ),
      m("influencer.review", "review",
        artifact: :none,
        # Who a template may name; the platform holds it from the opening.
        holders: [:witness],
        close: :ledger_record,
        returns: %{reopen: @review_done},
        opening: true,
        nothing_to_do: true,
        drop_words: @drop_words,
        run: %{turns_to: :platform, turn_bound: 0, owes_finish: false, unwakeable: :wait}
      ),
      m("influencer.deliver", "influencer-deliver",
        artifact: :none,
        # Who a template may name; the platform holds it from the opening.
        holders: [:witness],
        close: :settled,
        external_action: %{destination: "substack", action: "send"},
        guarded_by: "influencer.review",
        opening: true,
        nothing_to_do: true,
        run: %{turns_to: :platform, turn_bound: 0, owes_finish: false, unwakeable: :wait}
      )
    ]
  end

  defp m(key, verb, extra) do
    struct!(
      Manifest,
      [
        key: key,
        version: 1,
        plugin: "influencer",
        verbs: [verb],
        preconditions: @preconditions,
        # Its enable names the resident its tasks are bound to (xenia#26).
        enable: [
          %{
            name: :resident,
            kind: :resident,
            required: true,
            words: "The resident its tasks are bound to"
          }
        ],
        settlement: true,
        impl: @impl_module
      ] ++ extra
    )
  end
end
