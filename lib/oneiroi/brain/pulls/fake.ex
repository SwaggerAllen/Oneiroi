defmodule Oneiroi.Brain.Pulls.Fake do
  @moduledoc """
  The in-memory pull requests port (conventions §9): a pull request,
  its files and its checks, set by a test; the token each read was
  handed is kept, so a test can say whose it was. GitHub's failures are
  set by a test too (brain#168), and named by the real port's reading of
  them, so the fake refuses as GitHub would.
  """
  @behaviour Oneiroi.Brain.Pulls

  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Pulls.GitHub
  alias Oneiroi.Config.Secret

  @key {__MODULE__, :pulls}
  @tokens {__MODULE__, :tokens}
  @contained {__MODULE__, :contained}
  @refused {__MODULE__, :refused}
  @failing {__MODULE__, :failing}

  @doc "Sets pull request `number`: its row, its files (with patches) and its check runs."
  def put(number, pull, files, checks \\ []),
    do:
      :persistent_term.put(
        @key,
        Map.put(all(), number, %{pull: pull, files: files, checks: checks})
      )

  @doc "Makes reading pull request `number` raise, as a broken client would (brain#85)."
  def raise_on(number), do: :persistent_term.put(@key, Map.put(all(), number, :raise))

  @doc "Makes GitHub refuse `token` (a 401), as it does an expired or revoked one (brain#168)."
  def refuse(token),
    do:
      :persistent_term.put(
        @refused,
        MapSet.put(:persistent_term.get(@refused, MapSet.new()), token)
      )

  @doc """
  Makes every read of pull request `number` fail as GitHub would
  (brain#168): an answer `%{status: _, headers: _, body: _}`, or
  `:timeout` for none, until `clear/0`.
  """
  def fail(number, failure),
    do:
      :persistent_term.put(
        @failing,
        Map.put(:persistent_term.get(@failing, %{}), number, failure)
      )

  @doc "The tokens the reads were handed, in order, unwrapped (nil for anonymous)."
  def tokens, do: :persistent_term.get(@tokens, [])

  @doc "Makes `branch` contain commit `sha` (brain#164), as a release into it would."
  def contain(branch, sha),
    do:
      :persistent_term.put(
        @contained,
        MapSet.put(:persistent_term.get(@contained, MapSet.new()), {branch, sha})
      )

  @doc "Forgets every pull request, every commit contained and every token seen."
  def clear do
    :persistent_term.erase(@key)
    :persistent_term.erase(@tokens)
    :persistent_term.erase(@contained)
    :persistent_term.erase(@refused)
    :persistent_term.erase(@failing)
    :ok
  end

  @impl true
  def compare(_repo, base, head, token) do
    seen(token)
    with :ok <- refused(token), do: compared(base, head)
  end

  defp compared(base, head) do
    status =
      if MapSet.member?(:persistent_term.get(@contained, MapSet.new()), {base, head}),
        do: "behind",
        else: "ahead"

    {:ok, %{"status" => status}}
  end

  @impl true
  def pull(_repo, number, token) do
    seen(token)
    with :ok <- refused(token), :ok <- failing(number, token), do: with_pull(number, & &1.pull)
  end

  @impl true
  def files(_repo, number, token) do
    seen(token)
    with :ok <- refused(token), :ok <- failing(number, token), do: with_pull(number, & &1.files)
  end

  @impl true
  def checks(_repo, sha, token) do
    seen(token)
    with :ok <- refused(token), do: checked(sha)
  end

  defp checked(sha) do
    case Enum.find(Map.values(all()), &(get_in(&1.pull, ["head", "sha"]) == sha)) do
      nil -> {:ok, []}
      p -> {:ok, p.checks}
    end
  end

  defp refused(nil), do: :ok

  defp refused(token) do
    if MapSet.member?(:persistent_term.get(@refused, MapSet.new()), Secret.unwrap(token)),
      do: {:error, GitHub.refusal(%{status: 401}, token)},
      else: :ok
  end

  defp failing(number, token) do
    case Map.get(:persistent_term.get(@failing, %{}), number) do
      nil -> :ok
      :timeout -> {:error, GitHub.unanswered(%Req.TransportError{reason: :timeout})}
      answer -> {:error, GitHub.refusal(answer, token)}
    end
  end

  defp seen(nil), do: :persistent_term.put(@tokens, tokens() ++ [nil])
  defp seen(token), do: :persistent_term.put(@tokens, tokens() ++ [Secret.unwrap(token)])

  defp with_pull(number, take) do
    case Map.get(all(), number) do
      nil -> {:error, Error.new(:brain_pulls_absent, :brain_pulls_fake_not_found)}
      :raise -> raise ArgumentError, "a broken pull request client"
      p -> {:ok, take.(p)}
    end
  end

  defp all, do: :persistent_term.get(@key, %{})
end
