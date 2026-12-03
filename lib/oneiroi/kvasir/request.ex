defmodule Oneiroi.Kvasir.Request do
  @moduledoc """
  The closed, typed request language (db-access-consent §4.1, kvasir#4):
  one operation from the reviewed registry, one resident's one session
  and a bounded window, a selector of the operation's own typed values,
  a projection from its safe list, an order, an explicit limit, the
  requested return form, and the texts and fields the ask carries. No
  table, column, expression or join field exists in it; anything
  unknown or out of type fails closed, by the rule's name, never
  normalized into something that runs (T-V2).

  Validation reads the request alone: what it answers depends on
  nothing the evaluation will hold (§5.7).
  """

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kvasir.Canonical
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Operation
  alias Oneiroi.Kvasir.Operations

  @registry [Operations.MessagesWindow, Operations.MessagesByIds]

  @fields ~w(submission operation scope selector projection order limit form justification
             provider purpose disposition expiry incident)
  @scope_fields ~w(resident session from to)
  @forms ~w(boolean span full)
  @max_expiry 14 * 24 * 3600

  @typedoc "A request that passed validation."
  @type t :: %{
          op: module(),
          version: String.t(),
          submission: String.t(),
          form: String.t(),
          expiry: DateTime.t(),
          run: Operation.request()
        }

  @doc "The reviewed registry: every operation a request can name."
  @spec registry() :: [module()]
  def registry, do: @registry

  @doc "Validates a decoded request; the typed request, or the refusal naming its rule."
  @spec validate(map()) :: {:ok, t()} | {:error, Oneiroi.Kvasir.Error.t()}
  def validate(req) when is_map(req) do
    with :ok <- closed(req),
         {:ok, op} <- operation(req["operation"]),
         {:ok, scope} <- scope(req["scope"], op),
         {:ok, selector} <- selector(op, req["selector"]),
         {:ok, projection} <- projection(op, req["projection"]),
         {:ok, order} <- order(req["order"]),
         {:ok, limit} <- limit(op, req["limit"]),
         {:ok, form} <- form(req["form"]),
         :ok <- texts(req),
         {:ok, expiry} <- expiry(req["expiry"]) do
      {:ok,
       %{
         op: op,
         version: Operation.version(op),
         submission: req["submission"],
         form: form,
         expiry: expiry,
         run:
           Map.merge(scope, %{
             selector: selector,
             projection: projection,
             order: order,
             limit: limit
           })
       }}
    end
  end

  def validate(_other),
    do:
      {:error,
       Error.new(:kvasir_submission_malformed, :kvasir_request_submission_malformed_1,
         field: "request"
       )}

  @doc """
  The validation digest (§3, §6): the canonical request bytes and the
  operation implementation version, together; the scope, form, provider,
  purpose, disposition and expiry are inside the canonical bytes.
  Submission-side facts only, so identical whatever the evaluation holds.
  """
  @spec validation_digest(binary(), String.t()) :: String.t()
  def validation_digest(canonical, version) do
    {:ok, bytes} =
      Canonical.encode(%{
        "canonical" => Base.url_encode64(canonical, padding: false),
        "operation_version" => version
      })

    Canonical.digest(bytes)
  end

  defp closed(req) do
    cond do
      (extra = Map.keys(req) -- @fields) != [] ->
        {:error,
         Error.new(:kvasir_field_unknown, :kvasir_request_field_unknown_2,
           field: hd(Enum.sort(extra))
         )}

      (missing = @fields -- Map.keys(req)) != [] ->
        {:error,
         Error.new(:kvasir_field_missing, :kvasir_request_field_missing_3, field: hd(missing))}

      true ->
        :ok
    end
  end

  defp operation(name) when is_binary(name) do
    case Enum.find(@registry, &(&1.name() == name)) do
      nil ->
        {:error,
         Error.new(:kvasir_operation_unknown, :kvasir_request_operation_unknown_4,
           field: "operation"
         )}

      op ->
        {:ok, op}
    end
  end

  defp operation(_other),
    do:
      {:error,
       Error.new(:kvasir_operation_unknown, :kvasir_request_operation_unknown_5,
         field: "operation"
       )}

  defp scope(%{} = s, op) do
    with :ok <- if(Enum.sort(Map.keys(s)) == Enum.sort(@scope_fields), do: :ok, else: :scope),
         {:ok, resident} <- uuid(s["resident"]),
         true <-
           is_binary(s["session"]) and Regex.match?(~r/\A[A-Za-z0-9_-]{1,128}\z/, s["session"]),
         {:ok, from} <- instant(s["from"]),
         {:ok, to} <- instant(s["to"]),
         true <- DateTime.compare(from, to) == :lt,
         true <- DateTime.diff(to, from) <= op.max_window() do
      {:ok, %{resident: resident, session: s["session"], from: from, to: to}}
    else
      _no ->
        {:error,
         Error.new(:kvasir_scope_invalid, :kvasir_request_scope_invalid_6, field: "scope")}
    end
  end

  defp scope(_other, _op),
    do:
      {:error, Error.new(:kvasir_scope_invalid, :kvasir_request_scope_invalid_7, field: "scope")}

  defp selector(op, %{} = s) do
    case op.selector(s) do
      {:ok, typed} ->
        {:ok, typed}

      {:invalid, field} ->
        {:error, Error.new(:kvasir_value_invalid, :kvasir_request_value_invalid_8, field: field)}
    end
  end

  defp selector(_op, _other),
    do:
      {:error,
       Error.new(:kvasir_value_invalid, :kvasir_request_value_invalid_9, field: "selector")}

  defp projection(op, cols) when is_list(cols) and cols != [] do
    if Enum.all?(cols, &(is_binary(&1) and &1 in op.projections())) and Enum.uniq(cols) == cols,
      do: {:ok, cols},
      else:
        {:error,
         Error.new(:kvasir_projection_disallowed, :kvasir_request_projection_disallowed_10,
           field: "projection"
         )}
  end

  defp projection(_op, _other),
    do:
      {:error,
       Error.new(:kvasir_projection_disallowed, :kvasir_request_projection_disallowed_11,
         field: "projection"
       )}

  defp order("asc"), do: {:ok, :asc}
  defp order("desc"), do: {:ok, :desc}

  defp order(_other),
    do:
      {:error, Error.new(:kvasir_value_invalid, :kvasir_request_value_invalid_12, field: "order")}

  defp limit(op, n) when is_integer(n) and n >= 1 do
    if n <= op.max_limit(),
      do: {:ok, n},
      else:
        {:error,
         Error.new(:kvasir_limit_invalid, :kvasir_request_limit_invalid_13, field: "limit")}
  end

  defp limit(_op, _other),
    do:
      {:error, Error.new(:kvasir_limit_invalid, :kvasir_request_limit_invalid_14, field: "limit")}

  # Only the full form is built (kvasir#14): what the boolean and span
  # rungs answer for an operation is not yet said.
  defp form("full"), do: {:ok, "full"}

  defp form(f) when f in @forms,
    do: {:error, Error.new(:kvasir_form_unbuilt, :kvasir_request_form_unbuilt_15, field: "form")}

  defp form(_other),
    do:
      {:error, Error.new(:kvasir_value_invalid, :kvasir_request_value_invalid_16, field: "form")}

  defp texts(req) do
    checks = [
      {"submission", ~r/\A[A-Za-z0-9_-]{1,64}\z/},
      {"incident", ~r/\A[A-Za-z0-9_.:-]{1,64}\z/},
      {"provider", ~r/\A[A-Za-z0-9_.:\/@ -]{1,200}\z/},
      {"justification", 4_000},
      {"purpose", 1_000},
      {"disposition", 1_000}
    ]

    Enum.find_value(checks, :ok, fn {field, rule} ->
      if text?(req[field], rule),
        do: nil,
        else:
          {:error,
           Error.new(:kvasir_value_invalid, :kvasir_request_value_invalid_17, field: field)}
    end)
  end

  defp text?(v, %Regex{} = re), do: is_binary(v) and Regex.match?(re, v)
  defp text?(v, max), do: is_binary(v) and String.trim(v) != "" and String.length(v) <= max

  defp expiry(at) do
    now = Clock.now()

    with {:ok, at} <- instant(at),
         :gt <- DateTime.compare(at, now),
         true <- DateTime.diff(at, now) <= @max_expiry do
      {:ok, at}
    else
      _no ->
        {:error,
         Error.new(:kvasir_expiry_invalid, :kvasir_request_expiry_invalid_18, field: "expiry")}
    end
  end

  defp uuid(v) when is_binary(v) do
    case Ecto.UUID.cast(v) do
      {:ok, id} when id == v -> {:ok, id}
      _no -> :error
    end
  end

  defp uuid(_other), do: :error

  defp instant(v) when is_binary(v) do
    case DateTime.from_iso8601(v) do
      {:ok, at, 0} -> {:ok, at}
      _no -> :error
    end
  end

  defp instant(_other), do: :error
end
