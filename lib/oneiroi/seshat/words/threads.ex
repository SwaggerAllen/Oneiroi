defmodule Oneiroi.Seshat.Words.Threads do
  @moduledoc """
  A thread's words as the house reads them (seshat#59), from a thread
  already loaded: its kind and task (seshat#128), its posters, its last
  reply, the document a document post is on (seshat#83), and the whole
  thread or its newest replies as text. Pure: the loading is the
  workspace's.
  """

  alias Oneiroi.Seshat.Words.FrontMatter
  alias Oneiroi.Seshat.Words.Values

  @typedoc "A thread loaded whole: its trunk and replies, each a post with its front matter and body."
  @type thread :: %{trunk: post(), replies: [post()]}

  @typedoc "One post: its path, front matter and body."
  @type post :: %{optional(:path) => String.t(), meta: map(), body: String.t()}

  # ---- a thread's kind (seshat#128, #129) ----

  @doc """
  A thread's kind, fixed at its opening by its trunk's front matter,
  written once: `task` (a house queue task's one thread), `work_doc` (a
  document thread a task generated) or `house`, which every trunk with
  no kind is, the threads from before kinds among them. Takes the thread
  or its trunk's front matter.
  """
  @spec thread_kind(thread() | map()) :: String.t()
  def thread_kind(%{trunk: %{meta: meta}}), do: meta_kind(meta)

  def thread_kind(%{} = meta), do: meta_kind(meta)

  defp meta_kind(%{"thread_kind" => kind}) when kind in ["task", "work_doc"], do: kind
  defp meta_kind(_meta), do: "house"

  @doc "The task a task's thread or a work document thread belongs to; nil for a house thread."
  @spec thread_task(thread() | map()) :: pos_integer() | nil
  def thread_task(%{trunk: %{meta: meta}}), do: thread_task(meta)

  def thread_task(%{} = meta) do
    with true <- meta_kind(meta) != "house",
         {n, ""} <- Integer.parse(to_string(meta["task"] || "")) do
      n
    else
      _house -> nil
    end
  end

  @doc "Whether a thread is the house's: a house thread or a house document thread, never a task's (seshat#128)."
  @spec house_thread?(thread() | map()) :: boolean()
  def house_thread?(t), do: thread_kind(t) == "house"

  @doc "Who posted in a thread: the trunk's poster first, then each reply's."
  @spec poster_ids(thread()) :: [String.t() | nil]
  def poster_ids(t), do: [t.trunk.meta["by_id"] | Enum.map(t.replies, & &1.meta["by_id"])]

  # ---- the document a post is on (seshat#83) ----

  @doc "The document a document post is on, from its path, its latest draft's commit and its text (nil when it is gone)."
  @spec posted_document(String.t(), String.t() | nil, String.t() | nil) :: %{
          path: String.t(),
          commit: String.t() | nil,
          content: String.t(),
          present: boolean(),
          writing_turn: map() | nil
        }
  def posted_document(path, commit, text) do
    {meta, body} = FrontMatter.parse(to_string(text))

    %{
      path: path,
      commit: commit,
      content: body,
      present: is_binary(text),
      writing_turn: writing_turn(meta)
    }
  end

  @doc "The turn a document was written in, from its front matter: whose and its ref; nil when none is named."
  @spec writing_turn(map()) :: %{resident_id: String.t(), ref: String.t()} | nil
  def writing_turn(%{"written_in" => ref, "by_id" => author} = meta),
    do: %{resident_id: meta["edited_by_id"] || author, ref: ref}

  def writing_turn(_meta), do: nil

  # ---- a thread as text ----

  @doc """
  A thread whole as text: its trunk with its ballot's line, the document
  a document post is on (seshat#83), and every reply. `reacts`: the
  thread's reacts as its `reacts.md` stood at the commit read
  (seshat#161), with that commit, each shown after its post in a block
  marked as of the commit; none, no block.
  """
  @spec thread_text(String.t(), thread(), map() | nil, map() | nil) :: String.t()
  @spec thread_text(String.t(), thread(), map() | nil, map() | nil, {[map()], String.t() | nil}) ::
          String.t()
  def thread_text(thread, t, ballot, doc, reacts \\ {[], nil}) do
    head =
      "# #{t.trunk.meta["title"]}\n#{thread}, posted by #{t.trunk.meta["by"]} at #{t.trunk.meta["posted_at"]}" <>
        ballot_line(ballot)

    replies =
      Enum.map_join(t.replies, "\n\n", fn r ->
        reply_text(r, doc) <> reacts_block(reacts, reply_number(r))
      end)

    head <>
      "\n\n" <>
      String.trim(t.trunk.body) <>
      reacts_block(reacts, "trunk") <>
      doc_text(doc) <>
      if(replies == "", do: "\n\nNo replies yet.", else: "\n\n" <> replies)
  end

  defp reacts_block({reacts, commit}, post) do
    case Enum.filter(reacts, &(&1.post == post)) do
      [] ->
        ""

      mine ->
        "\n(reacts, as of #{if commit, do: Values.short_sha(commit), else: "the head"}: " <>
          Enum.map_join(mine, ", ", &"#{&1.glyph} by #{&1.by}") <> ")"
    end
  end

  defp reply_text(%{meta: %{"draft" => "changed"}} = r, _doc),
    do: "--- Reply ##{r.meta["reply"]}: #{String.trim(r.body)} (#{r.meta["at"]})"

  defp reply_text(r, doc) do
    vote = if r.meta["vote"], do: ", votes #{r.meta["vote"]}", else: ""
    answers = if r.meta["in_reply_to"], do: ", answering ##{r.meta["in_reply_to"]}", else: ""

    "--- Reply ##{r.meta["reply"]} by #{r.meta["by"]} at #{r.meta["at"]}#{vote}#{answers}#{earlier(r, doc)}:\n#{String.trim(r.body)}"
  end

  @doc "A thread's replies after reply `n` (seshat#112): how many, the latest number it has, and their words as the whole thread renders them, so a reader asks whether one new reply came without the thread again."
  @spec replies_after(thread(), map() | nil, non_neg_integer()) :: %{
          after: non_neg_integer(),
          count: non_neg_integer(),
          latest: non_neg_integer(),
          text: String.t()
        }
  def replies_after(t, doc, n) do
    later = Enum.filter(t.replies, &(reply_number(&1) > n))

    %{
      after: n,
      count: length(later),
      latest: last_reply(t),
      text: Enum.map_join(later, "\n\n", &reply_text(&1, doc))
    }
  end

  @doc "The number of a thread's last reply, 0 for none."
  @spec last_reply(thread()) :: non_neg_integer()
  def last_reply(t), do: Enum.max([0 | Enum.map(t.replies, &reply_number/1)])

  defp reply_number(%{meta: meta}) do
    case Integer.parse(to_string(meta["reply"] || "")) do
      {n, ""} -> n
      _unnumbered -> 0
    end
  end

  defp doc_text(nil), do: ""

  defp doc_text(%{present: false} = doc),
    do: "\n\n(#{doc.path} is no longer in the house.)"

  defp doc_text(doc),
    do:
      "\n\n=== #{doc.path}, its latest draft#{Values.draft_suffix(doc.commit)} ===\n#{String.trim(doc.content)}\n=== end of #{doc.path} ==="

  # A reply on an earlier draft than the latest says so (seshat#83).
  defp earlier(%{meta: %{"doc_commit" => c}}, %{commit: latest}) when c != latest,
    do: ", on an earlier draft (#{Values.short_sha(c)})"

  defp earlier(_reply, _doc), do: ""

  defp ballot_line(nil), do: ""

  defp ballot_line(%{closed_at: nil} = b),
    do:
      "\nBallot ##{b.number}, open until #{Values.iso(b.closes_at)}: #{votes_cast(length(b.votes))} so far."

  defp ballot_line(b),
    do: "\nBallot ##{b.number}, closed #{Values.iso(b.closed_at)}: #{b.outcome}"

  defp votes_cast(1), do: "1 vote cast"

  defp votes_cast(n), do: "#{n} votes cast"
end
