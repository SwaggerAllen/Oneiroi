defmodule Oneiroi.Gaia.Feedback do
  @moduledoc """
  The platform reports aggregate (gaia#20), one stream, `feedback`: each
  report numbered from 1, a bug or a feature request, filed by a person
  (their account) or a resident (with the witness's account beside it),
  in the reporter's own words, whole; and its status as it moves, new,
  in work, resolved or closed, each move with a note and its actor.

  A report converts into a triage candidate (gaia#66): one disposition,
  with the one thing it names, and a note. A conversion carries none of
  the report's words and leaves its status where it is; converting it
  again records the new candidate, which replaces the last.

  A memory report (gaia#67, #68) is a third kind on the same stream,
  numbered with the rest and keyed by the memory door's filing: the same
  key again records nothing, so a retry or a restart never files a second
  report for one filing. Its words are the filer's account alone, nil
  when a restricted subject withholds it.

  Who may move a report is the service's to check (the operator, or the
  triage resident): the aggregate holds what may follow what.
  """

  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Error
  alias Oneiroi.Gaia.Events

  defstruct next: 1, statuses: %{}, candidates: %{}, keys: %{}

  @kinds ~w(bug feature_request)
  @memory_kinds ~w(correction not_found)
  @statuses ~w(new in_work resolved closed)
  # Each disposition and the one name it carries, if any (gaia#66).
  @dispositions %{
    "duplicate" => :duplicate_of,
    "already_delivered" => :delivered_by,
    "needs_investigation" => nil,
    "accepted_as_task" => :task
  }
  @names [:duplicate_of, :delivered_by, :task]
  # A pull request (`#187`, `PR #187`) or a decision (`gaia#20`).
  @delivered ~r/\A(?:(?:PR )?#[0-9]+|[a-z][a-z0-9_-]*#[0-9]+)\z/
  @body 8_000
  @surface 200

  def execute(%__MODULE__{next: n}, %Commands.FileFeedback{} = c) do
    if valid?(c),
      do: %Events.FeedbackFiled{
        actor: c.actor,
        at: c.at,
        id: c.id,
        number: n,
        kind: c.kind,
        surface: String.trim(c.surface || ""),
        body: String.trim(c.body),
        trace_id: blank(c.trace_id),
        author_kind: Atom.to_string(c.actor.kind),
        author_id: c.actor.id,
        account_id: c.account_id,
        resident_id: c.resident_id
      },
      else: {:error, Error.new(:gaia_feedback_invalid, :gaia_feedback_file_invalid)}
  end

  def execute(%__MODULE__{keys: keys, next: n}, %Commands.FileMemoryReport{} = c) do
    cond do
      Map.has_key?(keys, c.key) ->
        []

      not memory_valid?(c) ->
        {:error, Error.new(:gaia_feedback_invalid, :gaia_feedback_memory_invalid)}

      true ->
        %Events.MemoryReportFiled{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: n,
          key: c.key,
          memory_kind: c.memory_kind,
          reason: c.reason,
          other: c.other,
          record_kind: c.record_kind,
          day: c.day,
          body: c.body,
          restricted: c.restricted == true,
          author_kind: Atom.to_string(c.actor.kind),
          author_id: c.actor.id,
          account_id: c.account_id,
          resident_id: c.resident_id
        }
    end
  end

  def execute(%__MODULE__{statuses: statuses}, %Commands.MoveFeedback{} = c) do
    cond do
      not Map.has_key?(statuses, c.number) ->
        {:error, Error.new(:gaia_no_such_feedback, :gaia_feedback_move_unknown)}

      c.status not in @statuses or not (is_binary(c.note) and String.trim(c.note) != "") ->
        {:error, Error.new(:gaia_feedback_invalid, :gaia_feedback_move_invalid)}

      statuses[c.number] == c.status ->
        []

      true ->
        %Events.FeedbackMoved{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: c.number,
          status: c.status,
          note: c.note
        }
    end
  end

  def execute(
        %__MODULE__{statuses: statuses, candidates: candidates},
        %Commands.ConvertFeedback{} = c
      ) do
    with :ok <- known(statuses, c.number),
         {:ok, disposition, named} <- disposition(c),
         :ok <- names(c, disposition, named, statuses),
         :ok <- noted(c.note) do
      candidate = Map.new(@names, &{&1, if(&1 == named, do: Map.get(c, &1))})
      candidate = Map.merge(candidate, %{disposition: disposition, note: c.note})

      if candidates[c.number] == candidate,
        do: [],
        else: %Events.FeedbackConverted{
          actor: c.actor,
          at: c.at,
          id: c.id,
          number: c.number,
          disposition: disposition,
          duplicate_of: candidate.duplicate_of,
          delivered_by: candidate.delivered_by,
          task: candidate.task,
          note: c.note
        }
    end
  end

  def apply(%__MODULE__{} = s, %Events.FeedbackFiled{} = e),
    do: %{s | next: e.number + 1, statuses: Map.put(s.statuses, e.number, "new")}

  def apply(%__MODULE__{} = s, %Events.MemoryReportFiled{} = e),
    do: %{
      s
      | next: e.number + 1,
        statuses: Map.put(s.statuses, e.number, "new"),
        keys: Map.put(s.keys, e.key, e.number)
    }

  def apply(%__MODULE__{} = s, %Events.FeedbackMoved{} = e),
    do: %{s | statuses: Map.put(s.statuses, e.number, e.status)}

  def apply(%__MODULE__{} = s, %Events.FeedbackConverted{} = e) do
    candidate = %{
      disposition: e.disposition,
      duplicate_of: e.duplicate_of,
      delivered_by: e.delivered_by,
      task: e.task,
      note: e.note
    }

    %{s | candidates: Map.put(s.candidates, e.number, candidate)}
  end

  # The conversion's checks (gaia#66), each refusal naming its own.
  defp known(statuses, number) do
    if Map.has_key?(statuses, number),
      do: :ok,
      else: {:error, Error.new(:gaia_no_such_feedback, :gaia_feedback_convert_unknown)}
  end

  defp disposition(%{disposition: d}) when d in [nil, ""],
    do: {:error, Error.new(:gaia_triage_disposition_required, :gaia_feedback_convert_disposition)}

  defp disposition(%{disposition: d}) do
    case Map.fetch(@dispositions, d) do
      {:ok, named} ->
        {:ok, d, named}

      :error ->
        {:error,
         Error.new(:gaia_triage_disposition_unknown, :gaia_feedback_convert_disposition_unknown,
           named: "#{inspect(d)} is no disposition"
         )}
    end
  end

  defp names(c, disposition, named, statuses) do
    case Enum.find(@names, &(&1 != named and not is_nil(Map.get(c, &1)))) do
      nil ->
        named_one(disposition, Map.get(c, named || :none), c.number, statuses)

      extra ->
        {:error,
         Error.new(:gaia_triage_name_extra, :gaia_feedback_convert_name_extra,
           named: "#{extra} is not what #{disposition} names"
         )}
    end
  end

  defp named_one("needs_investigation", _none, _number, _statuses), do: :ok

  defp named_one("duplicate", of, number, statuses) do
    cond do
      not (is_integer(of) and of > 0) ->
        {:error, Error.new(:gaia_triage_duplicate_required, :gaia_feedback_convert_duplicate)}

      of == number or not Map.has_key?(statuses, of) ->
        {:error,
         Error.new(:gaia_triage_duplicate_unknown, :gaia_feedback_convert_duplicate_unknown,
           named: if(of == number, do: "report ##{of} is this one", else: "no report ##{of}")
         )}

      true ->
        :ok
    end
  end

  defp named_one("already_delivered", by, _number, _statuses) do
    cond do
      not is_binary(by) or String.trim(by) == "" ->
        {:error, Error.new(:gaia_triage_delivery_required, :gaia_feedback_convert_delivery)}

      not Regex.match?(@delivered, by) ->
        {:error,
         Error.new(:gaia_triage_delivery_invalid, :gaia_feedback_convert_delivery_invalid,
           named: inspect(by)
         )}

      true ->
        :ok
    end
  end

  defp named_one("accepted_as_task", task, _number, _statuses) do
    if is_integer(task) and task > 0,
      do: :ok,
      else: {:error, Error.new(:gaia_triage_task_required, :gaia_feedback_convert_task)}
  end

  defp noted(note) do
    if is_binary(note) and String.trim(note) != "",
      do: :ok,
      else: {:error, Error.new(:gaia_triage_note_required, :gaia_feedback_convert_note)}
  end

  defp valid?(c) do
    c.kind in @kinds and is_binary(c.body) and String.trim(c.body) != "" and
      String.length(c.body) <= @body and String.length(c.surface || "") <= @surface and
      is_binary(c.account_id)
  end

  # The memory door built it (seshat#134); this holds only the shape the
  # stream keeps: a key, one of the two kinds, a reason, a day, an account
  # within #20's bound or none, and the filer's account.
  defp memory_valid?(c) do
    is_binary(c.key) and c.key != "" and c.memory_kind in @memory_kinds and
      is_binary(c.reason) and c.reason != "" and is_binary(c.record_kind) and
      is_binary(c.day) and is_binary(c.account_id) and
      (is_nil(c.body) or (is_binary(c.body) and String.length(c.body) <= @body)) and
      (is_nil(c.other) or (is_binary(c.other) and String.length(c.other) <= @body))
  end

  defp blank(nil), do: nil
  defp blank(text), do: if(String.trim(text) == "", do: nil, else: String.trim(text))
end
