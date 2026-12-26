defmodule Oneiroi.Seshat.Words do
  @moduledoc """
  The house files' words (`systems/seshat/words.md`): front matter read
  and written, the values it holds, the checks on a title and a text, the
  paths of a house's repository, and a loaded thread's kind, posters and
  text. Every function is pure, so the facade is the door with no
  instruments (`span: false`, systems/daedalus.md #14): these run per
  file and per post, inside reads and writes that are spanned already.

  The subsystem's facade (apsu#93): the workspace, the household, the
  turns, the sheet and citations call it here; the work is
  `Words.FrontMatter`'s, `Words.Values`'s, `Words.Paths`'s and
  `Words.Threads`'s. A leaf: it calls no subsystem but the kinds
  registry, for a household document's path.
  """

  use Boundary,
    deps: [
      Oneiroi.Seshat,
      Oneiroi.Seshat.Kinds
    ],
    exports: []

  use Oneiroi.Subsystem, system: :seshat, slug: :words

  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Words.Errors
  alias Oneiroi.Seshat.Words.FrontMatter
  alias Oneiroi.Seshat.Words.Paths
  alias Oneiroi.Seshat.Words.Threads
  alias Oneiroi.Seshat.Words.Values

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Seshat.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @typedoc "A thread loaded whole: its trunk and replies, each a post with its front matter and body."
  @type thread :: Threads.thread()

  # ---- front matter ----

  @doc "A file's front matter and body, `{meta, body}`; `{%{}, text}` when it has none."
  @spec front_matter(String.t()) :: {%{optional(String.t()) => String.t()}, String.t()}
  defexport(front_matter(text), span: false, do: FrontMatter.parse(text))

  @doc "A file's text from its front matter, in the order given, each value on one line, and its body."
  @spec render(Enumerable.t({term(), term()}), String.t()) :: String.t()
  defexport(render(meta, body), span: false, do: FrontMatter.render(meta, body))

  # ---- values ----

  @doc "A value as one line, its line breaks folded to spaces and trimmed; nil when blank."
  @spec one_line(term()) :: String.t() | nil
  defexport(one_line(value), span: false, do: Values.one_line(value))

  @doc "A string trimmed, nil when nothing is left; any other value as a string."
  @spec blank(term()) :: String.t() | nil
  defexport(blank(value), span: false, do: Values.blank(value))

  @doc "An instant as ISO 8601 to the second; nil stays nil, anything else as a string."
  @spec iso(DateTime.t() | term()) :: String.t() | nil
  defexport(iso(at), span: false, do: Values.iso(at))

  @doc "A positive integer as it is; anything else nil."
  @spec positive_integer(term()) :: pos_integer() | nil
  defexport(positive_integer(n), span: false, do: Values.positive_integer(n))

  @doc "A front matter field when it has a value: `[{key, value}]`, else `[]`."
  @spec optional_field(term(), term()) :: [{term(), term()}]
  defexport(optional_field(key, value), span: false, do: Values.optional_field(key, value))

  @doc "A commit's short form, its first twelve characters."
  @spec short_sha(String.t()) :: String.t()
  defexport(short_sha(sha), span: false, do: Values.short_sha(sha))

  @doc ~s(The note naming a draft by its commit, `", draft <short>"`; "" for none.)
  @spec draft_suffix(String.t() | nil) :: String.t()
  defexport(draft_suffix(sha), span: false, do: Values.draft_suffix(sha))

  @doc "Whether a title may be written: present and not too long, else the refusal naming which."
  @spec check_title(String.t() | nil) :: :ok | {:error, Error.t()}
  defexport(check_title(title), span: false, do: Values.check_title(title))

  @doc "Whether a text may be written: not too long, and not blank unless `optional?`; else the refusal naming which."
  @spec check_text(String.t(), boolean()) :: :ok | {:error, Error.t()}
  defexport(check_text(text, optional?), span: false, do: Values.check_text(text, optional?))

  # ---- paths ----

  @doc "`threads/<id>` from itself, its trunk's path, a reply's, or the id alone; nil for anything else."
  @spec thread_path(term()) :: String.t() | nil
  defexport(thread_path(name), span: false, do: Paths.thread_path(name))

  @doc "A reply's path in a thread: its number padded to four digits, then the writer's slug."
  @spec reply_path(String.t(), non_neg_integer(), String.t()) :: String.t()
  defexport(reply_path(thread, number, name),
    span: false,
    do: Paths.reply_path(thread, number, name)
  )

  @doc "A path in the household's repository: plain segments under a household kind's folder, else the refusal."
  @spec household_path(term()) :: {:ok, String.t()} | {:error, Error.t()}
  defexport(household_path(name), span: false, do: Paths.household_path(name))

  @doc "Whether a path is a post's: a thread's trunk or one of its replies."
  @spec post_path?(String.t()) :: boolean()
  defexport(post_path?(path), span: false, do: Paths.post_path?(path))

  @doc "A text as a path's slug: lower case, hyphenated, at most 60 characters; \"post\" when nothing is left."
  @spec slug(String.t()) :: String.t()
  defexport(slug(text), span: false, do: Paths.slug(text))

  @doc "The refusal for a thread that is not there, naming it."
  @spec no_thread(term()) :: {:error, Error.t()}
  defexport(no_thread(name), span: false, do: Paths.no_thread(name))

  # ---- a loaded thread ----

  @doc "A thread's kind (seshat#128): `task`, `work_doc` or `house`, from the thread or its trunk's front matter."
  @spec thread_kind(thread() | map()) :: String.t()
  defexport(thread_kind(thread_or_meta), span: false, do: Threads.thread_kind(thread_or_meta))

  @doc "The task a task's thread or a work document thread belongs to; nil for a house thread."
  @spec thread_task(thread() | map()) :: pos_integer() | nil
  defexport(thread_task(thread_or_meta), span: false, do: Threads.thread_task(thread_or_meta))

  @doc "Whether a thread is the house's, never a task's (seshat#128)."
  @spec house_thread?(thread() | map()) :: boolean()
  defexport(house_thread?(thread_or_meta),
    span: false,
    do: Threads.house_thread?(thread_or_meta)
  )

  @doc "Who posted in a thread: the trunk's poster first, then each reply's."
  @spec poster_ids(thread()) :: [String.t() | nil]
  defexport(poster_ids(thread), span: false, do: Threads.poster_ids(thread))

  @doc "The number of a thread's last reply, 0 for none."
  @spec last_reply(thread()) :: non_neg_integer()
  defexport(last_reply(thread), span: false, do: Threads.last_reply(thread))

  @doc "A thread whole as text, its ballot's line and the document a document post is on (seshat#83) with it."
  @spec thread_text(String.t(), thread(), map() | nil, map() | nil) :: String.t()
  defexport(thread_text(path, thread, ballot, doc),
    span: false,
    do: Threads.thread_text(path, thread, ballot, doc)
  )

  @doc "`thread_text/4` with the thread's reacts as of a commit (seshat#161), `{reacts, commit}`."
  @spec thread_text(String.t(), thread(), map() | nil, map() | nil, {[map()], String.t() | nil}) ::
          String.t()
  defexport(thread_text(path, thread, ballot, doc, reacts),
    span: false,
    do: Threads.thread_text(path, thread, ballot, doc, reacts)
  )

  @doc "A thread's replies after reply `n` (seshat#112): how many, the latest number and their words."
  @spec replies_after(thread(), map() | nil, non_neg_integer()) :: map()
  defexport(replies_after(thread, doc, n), span: false, do: Threads.replies_after(thread, doc, n))

  @doc "The document a document post is on (seshat#83), from its path, its latest draft's commit and its text."
  @spec posted_document(String.t(), String.t() | nil, String.t() | nil) :: map()
  defexport(posted_document(path, commit, text),
    span: false,
    do: Threads.posted_document(path, commit, text)
  )

  @doc "The turn a document was written in, from its front matter; nil when none is named."
  @spec writing_turn(map()) :: %{resident_id: String.t(), ref: String.t()} | nil
  defexport(writing_turn(meta), span: false, do: Threads.writing_turn(meta))
end
