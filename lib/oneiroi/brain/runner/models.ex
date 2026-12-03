defmodule Oneiroi.Brain.Runner.Models do
  @moduledoc """
  Which models a runner's backend can run, what it calls them, and what a
  turn of theirs is priced at (brain#154, #159, #160).

  An Anthropic model only for `claude-code`. Her pin is told to Claude
  Code as its exact version, never a floating alias (brain#160, the
  witness: "that was an oversight when I chose the model"):
  `anthropic/claude-opus-4.5` is `claude-opus-4-5`. A pin that itself
  floats (`~anthropic/claude-opus-latest`) is resolved to the newest
  version of its family the catalog lists (`anthropic/claude-opus-4.5`),
  and that version is the one told, priced and recorded on the ledger
  line, so the record says which model ran. A model the catalog does not
  price cannot run here: the runner's turns are priced at the catalog's
  API price for the version that ran (brain#160's fourth answer).
  """

  alias Oneiroi.Brain.Error
  alias Oneiroi.Nisaba

  @backends ["claude-code"]

  @doc """
  Her pin resolved for `backend`: `{:ok, %{model, backend_model,
  input_nanos, output_nanos}}`, `model` the exact version as the platform
  names it, or the error naming why it cannot run there.
  """
  @spec resolve(String.t() | nil, String.t()) :: {:ok, map()} | {:error, Error.t()}
  def resolve(_model, backend) when backend not in @backends,
    do:
      {:error,
       Error.new(:brain_runner_backend_unbuilt, :brain_runner_models_backend, backend: backend)}

  def resolve(model, "claude-code") when is_binary(model) do
    with {:ok, exact} <- exact(model),
         %{} = row <- Nisaba.catalog_model(exact) || unpriced(exact) do
      {:ok,
       %{
         model: exact,
         backend_model: exact |> String.trim_leading("anthropic/") |> String.replace(".", "-"),
         input_nanos: row.input_nanos || 0,
         output_nanos: row.output_nanos || 0
       }}
    end
  end

  def resolve(model, _backend), do: not_anthropic(model)

  defp not_anthropic(model),
    do:
      {:error,
       Error.new(:brain_runner_model_not_anthropic, :brain_runner_models_not_anthropic,
         model: model
       )}

  defp unpriced(model),
    do:
      {:error,
       Error.new(:brain_runner_model_unpriced, :brain_runner_models_unpriced, model: model)}

  @doc "Why her pin cannot run on `backend`, in a sentence for her witness; nil when it can."
  @spec reason(atom() | nil) :: String.t() | nil
  def reason(nil), do: nil

  def reason(:brain_runner_model_not_anthropic),
    do: "Her model is not an Anthropic model, so a Claude Code runner cannot run it."

  def reason(:brain_runner_model_unresolved),
    do: "Her model floats, and the catalog lists no exact version of its family to run."

  def reason(:brain_runner_model_unpriced),
    do: "The catalog has no price for her model, so a runner's turns could not be counted."

  def reason(:brain_runner_backend_unbuilt), do: "That backend is not built yet."

  # The exact version: a pinned one as it is, a floating one the newest of
  # its family in the catalog.
  defp exact(model) do
    case String.trim_leading(model, "~") do
      "anthropic/claude-" <> rest = slug when rest != "" ->
        case Regex.run(~r/\A([a-z]+)-latest\z/, rest) do
          [_whole, family] -> newest(family)
          nil -> {:ok, slug}
        end

      _other ->
        not_anthropic(model)
    end
  end

  defp newest(family) do
    pattern = ~r/\Aanthropic\/claude-#{family}-(\d+(?:\.\d+)*)\z/

    Nisaba.catalog()
    |> Enum.flat_map(fn row ->
      case Regex.run(pattern, row.model_id) do
        [_whole, version] ->
          [{version |> String.split(".") |> Enum.map(&String.to_integer/1), row.model_id}]

        nil ->
          []
      end
    end)
    |> Enum.max_by(&elem(&1, 0), fn -> nil end)
    |> case do
      {_version, slug} ->
        {:ok, slug}

      nil ->
        {:error,
         Error.new(:brain_runner_model_unresolved, :brain_runner_models_unresolved,
           family: family
         )}
    end
  end
end
