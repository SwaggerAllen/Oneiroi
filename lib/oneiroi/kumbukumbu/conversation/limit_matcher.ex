defmodule Oneiroi.Kumbukumbu.Conversation.LimitMatcher do
  @moduledoc """
  Whether a failed model request's error is a runtime's usage limit
  (kumbukumbu#171), read against the fixture recorded from a real limit
  run, `priv/fixtures/limits/<runtime>.json`:

      {"runtime", "recorded_at", "source",
       "patterns": [{"regex", "reset_capture" | null}],
       "sequence": [the whole hook sequence of the recorded run]}

  A pattern is a regular expression the error must match; its
  `reset_capture`, when given, names the capture group holding the reset,
  an ISO 8601 instant or Unix seconds. A runtime with no file, or a file
  with no pattern, matches nothing. No real Codex limit has been recorded:
  its file's patterns are provisional, written from Codex's error as its
  source describes it, until a real run records the text. Never the reply's prose, only
  an attempt's error. The files are read once and kept; the aggregate is
  handed the patterns at the command edge and applies them with
  `match_with/2`, which is pure.
  """

  @dir "priv/fixtures/limits"

  @type pattern :: {String.t(), String.t() | nil}

  @doc "`{:limit, reset}` when `error` is `runtime`'s recorded limit, else `:none`."
  @spec match(String.t() | nil, String.t() | nil) :: {:limit, DateTime.t() | nil} | :none
  def match(runtime, error), do: match_with(patterns(runtime), error)

  @doc "The recorded patterns for `runtime`, `[]` when none are recorded."
  @spec patterns(String.t() | nil) :: [pattern()]
  def patterns(runtime) when is_binary(runtime) do
    case fixture(runtime) do
      {:ok, %{"patterns" => patterns}} when is_list(patterns) ->
        for %{"regex" => regex} = p <- patterns,
            is_binary(regex),
            do: {regex, Map.get(p, "reset_capture")}

      _none ->
        []
    end
  end

  def patterns(_runtime), do: []

  @doc "The fixture recorded for `runtime`, decoded, or `:error` when there is none."
  @spec fixture(String.t()) :: {:ok, map()} | :error
  def fixture(runtime) when is_binary(runtime) do
    key = {__MODULE__, runtime}

    case :persistent_term.get(key, nil) do
      nil ->
        read = read(runtime)
        :persistent_term.put(key, read)
        read

      read ->
        read
    end
  end

  # The runtime is a registered name, checked against a slug before it
  # names a file under the app's own priv directory.
  # sobelow_skip ["Traversal.FileModule"]
  defp read(runtime) do
    if Regex.match?(~r/\A[a-z][a-z0-9-]{1,31}\z/, runtime) do
      path = Path.join([Application.app_dir(:oneiroi), @dir, runtime <> ".json"])

      with {:ok, body} <- File.read(path),
           {:ok, %{} = decoded} <- Jason.decode(body) do
        {:ok, decoded}
      else
        _missing -> :error
      end
    else
      :error
    end
  end

  @doc "Applies `patterns` to `error`: the first that matches decides, with its reset when it captures one."
  @spec match_with([pattern()], String.t() | nil) :: {:limit, DateTime.t() | nil} | :none
  def match_with(patterns, error) when is_list(patterns) and is_binary(error) do
    Enum.find_value(patterns, :none, fn {regex, capture} ->
      with {:ok, re} <- Regex.compile(regex),
           %{} = captures <- Regex.named_captures(re, error) || match_all(re, error) do
        {:limit, reset(captures, capture)}
      else
        _no -> nil
      end
    end)
  end

  def match_with(_patterns, _error), do: :none

  defp match_all(re, error), do: if(Regex.match?(re, error), do: %{}, else: nil)

  defp reset(captures, name) when is_binary(name) do
    case Map.get(captures, name) do
      text when is_binary(text) -> instant(String.trim(text))
      _none -> nil
    end
  end

  defp reset(_captures, _name), do: nil

  defp instant(text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} ->
        at

      _not_iso ->
        case Integer.parse(text) do
          {seconds, ""} -> unix(DateTime.from_unix(seconds))
          _neither -> nil
        end
    end
  end

  defp unix({:ok, at}), do: at
  defp unix(_out_of_range), do: nil
end
