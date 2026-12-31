defmodule Oneiroi.Seshat.Citations.Reasons do
  @moduledoc """
  The words a reader reads when a citation does not resolve, or resolves
  with a notice (seshat#152): one closed list, each reason a name the
  build uses and the words the decision gives it. Nothing outside this
  list is said of an unresolved citation that this module names; a
  reason's words carry their facts (a path, a commit, a count) and no
  more.

  Every resolution path answers from here (seshat#152): a document's and
  a pin's (seshat#145), the notices on a citation that still resolves
  (seshat#146, #151), a transcript's, the scopes' (seshat#147), code's
  and the outside sources'. Where a scope hides existence, the hidden
  and the absent read with one reason: `:not_published` for a
  housemate's, `:unknown_scope` for a scope the reader may not learn,
  `:no_such_document` for a house's hidden thread or document,
  `:unreachable_repository` for a private repository.
  """

  @reasons [
    # A document (seshat#145).
    :no_such_document,
    :no_document_holds,
    :unbound,
    :ambiguous,
    :removed,
    :archived,
    # A pin.
    :no_such_revision,
    :no_such_commit,
    :ambiguous_commit,
    :malformed_pin,
    # Notices on a citation that still resolves.
    :anchor_not_found,
    :changed_since,
    :index_moving,
    :followed_from,
    :refetched,
    # A transcript.
    :turn_not_found,
    :private_to_her,
    :unreachable_record,
    # Scopes.
    :not_published,
    :not_yours,
    :witnesses_read_off,
    :no_house,
    :workspace_removed,
    :unknown_scope,
    :unreachable_server,
    :unreachable_scope,
    # Code.
    :unreachable_repository,
    :unreachable_commit,
    :code_needs_pin,
    # Outside sources.
    :commissioned_no_copy,
    :no_copy_at,
    # A malformed ref of a kind whose refs are exact (apsu#70).
    :malformed_ref,
    # A queue's targets (sunna#223, seshat#168).
    :no_such_task,
    :no_such_step,
    :no_such_question,
    :step_removed_by_edit,
    :step_removed_by_reset,
    :no_before_record,
    :asking_step_removed,
    :question_withdrawn,
    :task_archived,
    :task_dropped,
    # A platform decision (seshat#169).
    :no_such_decision,
    :decision_superseded,
    :decision_retired,
    :decision_proposed,
    :decision_changed_since,
    # A spec section (seshat#171).
    :no_such_section,
    :no_section_now,
    :section_renamed,
    :section_ambiguous,
    :section_was_ambiguous,
    # A thread's reply (seshat#171).
    :no_such_reply,
    :no_such_reply_at_pin,
    # An outside message and a drafted reply (xenia#25): a blocked
    # sender's number and a number never given read alike.
    :no_such_message,
    :no_such_reply_draft
  ]

  # The five answers the list keeps by their words and no reason's name
  # (seshat#152, 2.25 q1): a record kind's missing row, a session that is
  # not there, an unknown outside source, a registered document whose
  # file is gone, and a malformed citation other than its pin.
  @unnamed [:missing_row, :no_session, :unknown_source, :file_missing, :malformed]

  @type reason :: atom()

  @doc "Every reason the list names."
  @spec all() :: [reason()]
  def all, do: @reasons

  @doc "The answers the list keeps by their words alone, with reason nil (seshat#152)."
  @spec unnamed() :: [atom()]
  def unnamed, do: @unnamed

  @doc """
  An unnamed answer's words (seshat#152): `:missing_row` its `kind` and
  `ref` ("no bookmark 42"); `:no_session` its `key`; `:unknown_source`
  its `kind` and `ref`, and `hint: true` the way to commission it;
  `:file_missing` its `path`; `:malformed` the `form` it is not and its
  `shape`, or the `text` that is no citation.
  """
  @spec unnamed_words(atom(), keyword()) :: String.t()
  def unnamed_words(:missing_row, f), do: "no #{f[:kind]} #{f[:ref]}"
  def unnamed_words(:no_session, f), do: "no session #{f[:key]}"

  def unnamed_words(:unknown_source, f),
    do:
      "no external source #{f[:kind]}/#{f[:ref]}" <>
        if(f[:hint], do: "; external_add commissions it by its URL", else: "")

  def unnamed_words(:file_missing, f), do: "#{f[:path]} is missing from the repository"

  def unnamed_words(:malformed, f) do
    if f[:text],
      do: "not a citation: #{f[:text]}",
      else: "not a #{f[:form]} citation: #{f[:shape]}"
  end

  @doc """
  A reason's words. Those that carry facts take them: `:ambiguous` its
  count; `:removed` its date and by whom (`by:` a party's kind, `who:` a house author's name); `:archived` its date, by whom,
  why and where; `:no_such_revision` its path and commit;
  `:changed_since` its pin, and `read: true` the pinned read's pointer,
  `replies:` a thread's count since, `branch: true` or `gone: path`
  code's default branch (seshat#146); `:followed_from` its path;
  `:refetched` `copy:` the latest copy's date or `cited_copy:` the cited
  one's (seshat#151); `:no_copy_at` its commit.
  """
  @spec words(reason(), keyword()) :: String.t()
  def words(reason, facts \\ [])

  def words(:no_such_document, _), do: "no such document"
  def words(:no_document_holds, _), do: "no document holds this path"
  def words(:unbound, _), do: "no document held this path when cited"
  def words(:ambiguous, f), do: "ambiguous: #{f[:count]} documents have held this path"
  def words(:removed, f), do: "removed on #{day(f[:at])} by #{whom(f)}"

  def words(:archived, f),
    do: "archived to #{f[:to]} on #{day(f[:at])} by the #{f[:by]}: #{f[:why]}"

  def words(:no_such_revision, f), do: "no such revision: #{f[:path]} held nothing at #{f[:pin]}"
  def words(:no_such_commit, _), do: "no such commit"
  def words(:ambiguous_commit, _), do: "ambiguous commit"
  def words(:malformed_pin, _), do: "malformed pin"
  def words(:anchor_not_found, _), do: "anchor not found"

  def words(:changed_since, f),
    do: "cited at #{f[:pin]}; changed since" <> what_changed(f) <> pinned_read(f)

  def words(:index_moving, f), do: "Index being moved from #{f[:old]} to #{f[:new]}"
  def words(:followed_from, f), do: "followed from #{f[:path]}"
  def words(:refetched, f), do: copy_of(f) <> "refetched since this was cited"
  def words(:turn_not_found, _), do: "turn not found"
  def words(:private_to_her, _), do: "private to her"
  def words(:unreachable_record, _), do: "unreachable record"
  def words(:not_published, _), do: "not published to you"
  def words(:not_yours, _), do: "not yours"
  def words(:witnesses_read_off, _), do: "witnesses_read is off by household ballot (seshat#69)"
  def words(:no_house, _), do: "no house"
  def words(:workspace_removed, _), do: "removed"
  def words(:unknown_scope, _), do: "unknown scope"
  def words(:unreachable_server, _), do: "unreachable server"
  def words(:unreachable_scope, _), do: "unreachable scope"
  def words(:unreachable_repository, _), do: "unreachable repository"
  def words(:unreachable_commit, _), do: "unreachable commit"
  def words(:code_needs_pin, _), do: "a code citation needs a pin"
  def words(:commissioned_no_copy, _), do: "commissioned and has no copy yet"
  def words(:no_copy_at, f), do: "no copy at #{f[:pin]}"
  def words(:malformed_ref, _), do: "malformed ref"
  def words(:no_such_task, _), do: "no such task"
  def words(:no_such_step, _), do: "no such step"
  def words(:no_such_question, _), do: "no such question"

  def words(:step_removed_by_edit, f),
    do: "removed by a layer edit on #{day(f[:at])} by #{whom(f)}"

  def words(:step_removed_by_reset, f) do
    how =
      case f[:how] do
        "cancelled" ->
          "cancelled" <> if(f[:holder], do: " with its holder #{f[:holder]}", else: "")

        _replaced ->
          "replaced"
      end

    "removed by the #{f[:reset]} reset on #{day(f[:at])} by #{whom(f)}, #{how}" <>
      if(f[:reason], do: ": #{f[:reason]}", else: "")
  end

  def words(:no_before_record, _), do: "no before-record was kept"
  def words(:asking_step_removed, f), do: "its asking step #{f[:step]} was removed (#{f[:line]})"

  def words(:question_withdrawn, f),
    do: "withdrawn by the platform at the #{f[:reset]} reset on #{day(f[:at])}"

  def words(:task_archived, f), do: "archived on #{day(f[:at])} by #{whom(f)}"
  def words(:task_dropped, f), do: "dropped on #{day(f[:at])}"
  def words(:no_such_decision, _), do: "no such decision on the default branch"
  def words(:decision_superseded, f), do: "superseded, by #{f[:by]}"
  def words(:decision_retired, f), do: "retired, by #{f[:by]}"
  def words(:decision_proposed, _), do: "proposed and not built"

  def words(:decision_changed_since, f),
    do: "cited at #{f[:pin]}; amended since; @#{f[:pin]} reads the cited version"

  def words(:no_such_section, f),
    do: "no such section: no heading carries §#{f[:number]}" <> at_pin(f[:pin])

  def words(:no_section_now, f),
    do: "no section #{f[:number]} on the default branch; at #{f[:pin]} it was #{f[:held]}"

  def words(:section_renamed, f),
    do:
      "cited at #{f[:pin]} under “#{f[:then]}”; its heading now reads “#{f[:now]}”; @#{f[:pin]} reads the cited version"

  def words(:section_ambiguous, f) do
    "§#{f[:number]} is ambiguous at #{f[:at]}: #{length(f[:headings])} headings carry it, " <>
      headings(f[:headings]) <> if(f[:held], do: "; #{f[:held]}", else: "")
  end

  def words(:section_was_ambiguous, f),
    do:
      "cited at #{f[:pin]}, where §#{f[:number]} was ambiguous: #{length(f[:headings])} headings carried it, " <>
        headings(f[:headings])

  def words(:no_such_reply, _), do: "no such reply"
  def words(:no_such_reply_at_pin, f), do: "no such reply at #{f[:pin]}"
  def words(:no_such_message, _), do: "no message you can read has that number"
  def words(:no_such_reply_draft, _), do: "no such drafted reply"

  defp at_pin(nil), do: " on the default branch"
  defp at_pin(pin), do: " at #{pin}"

  defp headings(hs), do: Enum.map_join(hs, ", ", &"“#{&1.words}” (line #{&1.line})")

  # By whom: a party's kind ("the witness"), or a house's author by name.
  defp whom(f), do: if(f[:who], do: f[:who], else: "the #{f[:by]}")

  # What changed, where the decision says it (seshat#146): a thread's
  # replies since the pin, code on its default branch.
  defp what_changed(f) do
    cond do
      f[:replies] == 1 -> ": 1 reply"
      is_integer(f[:replies]) -> ": #{f[:replies]} replies"
      f[:gone] -> ": no longer at #{f[:gone]} on the default branch"
      f[:branch] -> " on the default branch"
      true -> ""
    end
  end

  defp pinned_read(f), do: if(f[:read], do: "; @#{f[:pin]} reads the cited version", else: "")

  # Which copy (seshat#151): the latest's date when it is read, the
  # cited one's when a pin bound it.
  defp copy_of(f) do
    cond do
      f[:cited_copy] -> "cited at the copy of #{day(f[:cited_copy])}; "
      f[:copy] -> "copy of #{day(f[:copy])}; "
      true -> ""
    end
  end

  defp day(%DateTime{} = at), do: at |> DateTime.to_date() |> Date.to_iso8601()
  defp day(other), do: to_string(other)
end
