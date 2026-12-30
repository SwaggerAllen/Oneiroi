defmodule Oneiroi.Brain.Tools.Verbs.Address do
  @moduledoc """
  The verb grammar's addresses (brain/tools#4): one reading of `target`
  for every tool, in one fixed order, the first line that fits deciding.

  1. A full citation, whole.
  2. A prefix (`house:`, `mine:`, `succession:`, `succession/<name>:`,
     `library:`, `repo/`, `code/`), which says where outright; the rest
     after a house, mine or succession prefix is read again by lines 1, 3
     and 4, and a plain path there is the house's, never her library's.
  3. A short form matching its row in full.
  4. `threads/…`, `tasks/…`, `shared/…`, `CONTRACT.md` and `SHEET.md`, as
     the house's.
  5. Anything else, a path in her library.

  `parse/1` says only what the address is; which handler it reaches is
  the mapping's (`Oneiroi.Brain.Tools.Verbs.Mapping`), and a form a tool
  does not take is refused there, naming the forms it does.
  """

  @typedoc "A read address: its form, its parts and where it was said to be."
  @type t :: %{
          form: atom(),
          caps: %{String.t() => term()},
          space: nil | String.t(),
          resident: nil | String.t(),
          text: String.t()
        }

  @house_roots ~w(threads/ tasks/ shared/)
  @house_files ~w(CONTRACT.md SHEET.md)

  # A citation (apsu#63's grammar, `Oneiroi.Ref`): a scope, a kind and a
  # ref, a pin and an anchor optional. Read here only whole.
  @citation Regex.compile!(
              ~S"\A(?<scope>github/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+|house/[a-z][a-z0-9-]{1,39}|succession/[a-z][a-z0-9-]*-[0-9]+|[a-z][a-z0-9-]*)(?:@[a-z0-9-]+(?:\.[a-z0-9-]+)+)?:(?<kind>[a-z][a-z0-9_-]*)/(?<ref>[A-Za-z0-9_-](?:[A-Za-z0-9_.\/:-]*[A-Za-z0-9_-])?)(?:@[A-Za-z0-9]*)?(?:#[A-Za-z0-9_-](?:[A-Za-z0-9_.:-]*[A-Za-z0-9_-])?)?\z"
            )

  @house_citation_kinds ~w(thread doc)
  @source_kinds ~w(web doc)

  # The short forms (brain/tools#4's address table), each matched in full.
  # A placeholder is one segment; `*` takes the rest; `int` a whole
  # number; `day` an ISO date; `step` a task's step (12.3); `question`
  # a question's citation (12.3/q1); `notice` filing:<n> or write:<n>.
  @short [
    {:task, "task/{n:int}"},
    {:step, "step/{step:step}"},
    {:question, "question/{question:question}"},
    # An old question's id (sunna#197), a permanent alias of its citation.
    {:question_alias, "question/{alias:step}"},
    {:mark, "mark/{n:int}"},
    {:batch, "batch/{n:int}"},
    {:letter, "letter/{n:int}"},
    {:self_letter, "self_letter/{n:int}"},
    {:inbox, "inbox"},
    {:message, "message/{n:int}"},
    {:mail_thread, "mail-thread/{name*}"},
    {:draft, "draft/{n:int}"},
    {:bookmark, "bookmark/{n:int}"},
    {:habit, "habit/{n:int}"},
    {:seed, "seed/{n:int}"},
    {:position, "position/{n:int}"},
    {:prediction, "prediction/{n:int}"},
    {:date, "date/{n:int}"},
    {:commitment, "commitment/{n:int}"},
    {:intention, "intention/{n:int}"},
    {:figure, "figure/{key*}"},
    # A noun, or a part of one by the id a search or a read printed: the
    # whole id is the handler's `noun`, its kind of part kept.
    {:noun, "{part:nounref}/{id*}"},
    {:proposed_bookmark, "proposed-bookmark/{ref*}"},
    {:soul_edit, "soul-edit/{ref*}"},
    {:revision, "revision/{n:int}"},
    {:correction, "correction/{n:int}"},
    {:gate, "gate/{n:int}"},
    {:plugin_proposal, "plugin-proposal/{n:int}"},
    {:classification, "classification/{record*}"},
    {:citation_migration, "citation-migration"},
    {:contract, "contract/{n:int}"},
    {:journal_today, "journal/today/{n:int}"},
    {:journal_row, "journal/{day:day}/{n:int}"},
    {:journal_day, "journal/{day:day}"},
    {:transcript_call, "transcript/{session}/{turn}/{n:int}"},
    {:transcript_turn, "transcript/{session}/{turn}"},
    {:transcript, "transcript/{session}"},
    {:turn_this, "turn/this"},
    {:turn, "turn/{ref*}"},
    {:scene, "scenes/{day:day}/{n:int}"},
    {:soul, "soul/{n:int}"},
    {:identity, "identity/{file}"},
    {:book_contents, "book/{slug}/contents"},
    {:book_unit, "book/{slug}/{unit*}"},
    {:book, "book/{slug}"},
    {:external, "external/{n:int}"},
    {:route, "route/{key*}"},
    {:digest, "digest"},
    {:state, "state/{key*}"},
    {:free_time_plan, "free-time/plan"},
    {:budget, "budget"},
    {:health, "health"},
    {:work_line, "work-line"},
    {:work_reads, "work-reads"},
    {:surface_co_use, "surface/co-use"},
    {:surface, "surface"},
    {:trial_account, "trial/account"},
    {:presence_item, "presence/{item*}"},
    {:presence, "presence"},
    {:filing, "filing/{n:int}"},
    {:notice, "notice/{notice:notice}"},
    {:memory_use, "memory-use/{turn*}"},
    {:dispute, "dispute/{ref*}"},
    {:wash, "wash/{ref*}"},
    {:custody, "custody/{buffer*}"},
    {:plugin, "plugin/{key*}"},
    # A household template, by name: the gate act on a template (brain/queue#3).
    {:template, "template/{name}"},
    {:tag, "tag/{slug*}"},
    {:domain_witness, "domain/witness/{slug}"},
    {:domain_mine, "domain/mine/{slug}"},
    {:domain, "domain/{slug}"},
    {:changes, "changes/{id*}"},
    {:house_contract, "house/contract"},
    {:house_sheet, "house/sheet"},
    {:succession, "succession"},
    {:succession_named, "succession/{name}"},
    {:pr_diffs, "pr/{n:int}/diffs"},
    {:pr, "pr/{n:int}"},
    {:conversation_this, "conversation/this"}
  ]

  # One concrete address for every form (brain/tools#18), shown beside its
  # template wherever a form is offered or refused; each one parses back
  # to its own form, which the suite checks for every form a tool takes.
  @examples %{
    task: "task/54",
    step: "step/54.8",
    question: "question/54.8/q1",
    question_alias: "question/54.9",
    mark: "mark/3",
    batch: "batch/2",
    letter: "letter/57",
    self_letter: "self_letter/4",
    inbox: "inbox",
    message: "message/12",
    mail_thread: "mail-thread/garden-plans",
    draft: "draft/2",
    bookmark: "bookmark/31",
    habit: "habit/2",
    seed: "seed/5",
    position: "position/3",
    prediction: "prediction/2",
    date: "date/4",
    commitment: "commitment/6",
    intention: "intention/3",
    figure: "figure/pages-read",
    noun: "noun/n7k2",
    proposed_bookmark: "proposed-bookmark/pb4",
    soul_edit: "soul-edit/se2",
    revision: "revision/2",
    correction: "correction/3",
    gate: "gate/7",
    plugin_proposal: "plugin-proposal/2",
    classification: "classification/writing/dawn.md",
    citation_migration: "citation-migration",
    contract: "contract/3",
    journal_today: "journal/today/2",
    journal_row: "journal/2026-12-30/2",
    journal_day: "journal/2026-12-30",
    transcript_call: "transcript/chat-41/t3/2",
    transcript_turn: "transcript/chat-41/t3",
    transcript: "transcript/chat-41",
    turn_this: "turn/this",
    turn: "turn/t3",
    scene: "scenes/2026-12-30/1",
    soul: "soul/3",
    identity: "identity/IDENTITY.md",
    book_contents: "book/middlemarch/contents",
    book_unit: "book/middlemarch/3",
    book: "book/middlemarch",
    external: "external/4",
    route: "route/weather",
    digest: "digest",
    state: "state/reading-plan",
    free_time_plan: "free-time/plan",
    budget: "budget",
    health: "health",
    work_line: "work-line",
    work_reads: "work-reads",
    surface_co_use: "surface/co-use",
    surface: "surface",
    trial_account: "trial/account",
    presence_item: "presence/2",
    presence: "presence",
    filing: "filing/3",
    notice: "notice/filing:3",
    memory_use: "memory-use/t3",
    dispute: "dispute/d2",
    wash: "wash/w2",
    custody: "custody/b2",
    plugin: "plugin/weather",
    template: "template/implement",
    tag: "tag/work",
    domain_witness: "domain/witness/recovery",
    domain_mine: "domain/mine/recovery",
    domain: "domain/recovery",
    changes: "changes/c3",
    house_contract: "house/contract",
    house_sheet: "house/sheet",
    succession: "succession",
    succession_named: "succession/lily",
    pr_diffs: "pr/12/diffs",
    pr: "pr/12",
    conversation_this: "conversation/this",
    library: "writing/dawn.md",
    house_path: "shared/plan.md",
    reply: "threads/garden#3",
    citation_house: "house/oak:thread/garden@1a2b3c4",
    citation_own: "ada:wiki/tea",
    citation_source: "ada:web/rain-study",
    citation_code: "github/acme/app:pr/12",
    citation_queue: "house/oak:task/54",
    repo: "repo/README.md",
    code: "code/lib/app.ex",
    url: "https://example.com/page"
  }

  @doc "A concrete address of `form` (brain/tools#18); nil for a form without one."
  def example(form), do: Map.get(@examples, form)

  @doc "Every form's example, as `%{form => address}`."
  def examples, do: @examples

  @doc "Every short form, as `{form, template}`, in the order they are tried."
  def short_forms, do: @short

  @compiled Enum.map(@short, fn {form, template} ->
              {form, template}
            end)

  @doc "Read `target` by brain/tools#4's order."
  @spec parse(String.t()) :: t()
  def parse(target) when is_binary(target) do
    text = String.trim(target)
    parse_text(text) |> Map.put(:text, text)
  end

  defp parse_text(text) do
    url(text) || citation(text) || prefixed(text) || short(text) || root(text) || library(text)
  end

  # A web address, which only `fetch` takes (brain/tools#4).
  defp url(text) do
    if Regex.match?(~r{\Ahttps?://\S+\z}, text), do: at(:url, %{"url" => text})
  end

  # The words a prefix is spelled with are no resident's slug.
  @prefix_words ~w(house mine succession library)

  # 1. A full citation, by its scope.
  defp citation(text) do
    case Regex.named_captures(@citation, text) do
      nil -> nil
      %{"scope" => scope} when scope in @prefix_words -> nil
      captures -> at(citation_form(captures), %{"citation" => text})
    end
  end

  defp citation_form(%{"scope" => "github/" <> _}), do: :citation_code

  defp citation_form(%{"scope" => "house/" <> _, "kind" => kind})
       when kind in @house_citation_kinds,
       do: :citation_house

  defp citation_form(%{"scope" => "succession/" <> _, "kind" => kind})
       when kind in @house_citation_kinds,
       do: :citation_house

  defp citation_form(%{"scope" => "house/" <> _}), do: :citation_queue
  defp citation_form(%{"scope" => "succession/" <> _}), do: :citation_queue
  defp citation_form(%{"kind" => kind}) when kind in @source_kinds, do: :citation_source
  defp citation_form(_captures), do: :citation_own

  # 2. A prefix. The house's, her own and a succession's wrap an address
  # read again, with the space they name; a path under them is the house's.
  defp prefixed("house:" <> rest), do: within(rest, nil, nil)
  defp prefixed("mine:" <> rest), do: within(rest, "mine", nil)
  defp prefixed("succession:" <> rest), do: within(rest, "succession", nil)
  defp prefixed("library:" <> rest), do: at(:library, %{"path" => rest})
  defp prefixed("repo/" <> rest), do: at(:repo, %{"path" => rest})
  defp prefixed("code/" <> rest), do: at(:code, %{"path" => rest})

  defp prefixed("succession/" <> rest) do
    # Whose succession, by her slug or her name as the roster gives it.
    case Regex.run(~r{\A([A-Za-z][A-Za-z0-9-]*):(.+)\z}s, rest) do
      [_, name, inner] -> within(inner, "succession", name)
      nil -> nil
    end
  end

  defp prefixed(_text), do: nil

  defp within(inner, space, resident) do
    read = citation(inner) || short(inner) || house_path(inner)
    %{read | space: space, resident: resident} |> Map.put(:prefixed, true)
  end

  # 3. A short form, matched in full; a placeholder's kind must fit.
  defp short(text) do
    Enum.find_value(@compiled, fn {form, template} ->
      case match(template, text) do
        nil -> nil
        caps -> at(form, caps)
      end
    end)
  end

  # 4. The house's own paths, with space left out.
  defp root(text) do
    if house?(text), do: house_path(text)
  end

  defp house?(text),
    do: Enum.any?(@house_roots, &String.starts_with?(text, &1)) or text in @house_files

  # A house path, or a thread's reply or post after #.
  defp house_path(text) do
    case String.split(text, "#", parts: 2) do
      [thread, anchor] when anchor != "" -> at(:reply, %{"thread" => thread, "post" => anchor})
      _ -> at(:house_path, %{"path" => text})
    end
  end

  # 5. Her library.
  defp library(text), do: at(:library, %{"path" => text})

  defp at(form, caps), do: %{form: form, caps: caps, space: nil, resident: nil}

  @doc "Match `text` against a template in full; the captures, or nil."
  def match(template, text) do
    regex = template_regex(template)

    case Regex.named_captures(regex, text) do
      nil -> nil
      caps -> caps |> Map.new(fn {k, v} -> {k, cast(placeholder_kind(template, k), v)} end)
    end
  end

  @doc "Write an address from a template and its values."
  def format(template, values) do
    Regex.replace(~r/\{([a-z_]+)(?::[a-z]+)?\*?\}/, template, fn _, name ->
      to_string(Map.fetch!(values, name))
    end)
  end

  defp template_regex(template) do
    parts =
      Regex.split(~r/\{[a-z_]+(?::[a-z]+)?\*?\}/, template, include_captures: true, trim: true)

    body =
      Enum.map_join(parts, fn part ->
        case Regex.run(~r/\A\{([a-z_]+)(?::([a-z]+))?(\*)?\}\z/, part) do
          [_, name, kind, star] -> "(?<#{name}>#{pattern(kind, star)})"
          [_, name, kind] -> "(?<#{name}>#{pattern(kind, "")})"
          [_, name] -> "(?<#{name}>#{pattern("", "")})"
          nil -> Regex.escape(part)
        end
      end)

    Regex.compile!("\\A" <> body <> "\\z", "s")
  end

  defp pattern("nounref", _), do: "(?:noun|observation|alias|statement|candidate)"
  defp pattern("int", _), do: "[0-9]+"
  defp pattern("day", _), do: "[0-9]{4}-[0-9]{2}-[0-9]{2}"
  defp pattern("step", _), do: "[0-9]+\\.[0-9]+"
  defp pattern("question", _), do: "[0-9]+\\.[0-9]+/q[0-9]+"
  defp pattern("notice", _), do: "(?:filing|write):[0-9]+"
  defp pattern(_kind, "*"), do: ".+"
  defp pattern(_kind, _), do: "[^/#]+"

  defp placeholder_kind(template, name) do
    case Regex.run(~r/\{#{name}(?::([a-z]+))?\*?\}/, template) do
      [_, kind] -> kind
      _ -> ""
    end
  end

  defp cast("int", v), do: String.to_integer(v)
  defp cast(_kind, v), do: v

  @doc "The template a short form is written by."
  def template(form) do
    case List.keyfind(@short, form, 0) do
      {^form, template} -> template
      nil -> nil
    end
  end
end
