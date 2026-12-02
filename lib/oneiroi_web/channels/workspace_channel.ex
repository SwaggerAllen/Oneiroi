defmodule OneiroiWeb.WorkspaceChannel do
  @moduledoc """
  A succession's workspace's change notices (brain#145, seshat#114):
  `workspace:<id>`, the sibling of `house:<household_id>`, joined by a
  witness on the workspace's Gaia roster alone (gaia#61). Each write to
  its repository arrives as a `notice` (`{kind, stream, ref, position}`:
  a thread's path, or `workspace` for a document or WORKSPACE.md), never
  its words, so a page reads it again through the routes, which check the
  roster again. A witness who leaves the roster stops hearing it: the
  roster is read again at each notice.
  """
  use Phoenix.Channel

  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Gaia.Principal

  # Its threads, its documents, and its own queue's tasks (sunna#135:
  # `queue-<id>` and `task-<id>-<n>` are announced as `queue`).
  @streams ["threads", "workspace", "queue"]
  # A workspace's id is a registry row's; nothing else is looked up.
  @uuid ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/

  @impl Phoenix.Channel
  def join("workspace:" <> workspace_id, _params, socket) do
    %Principal{account_id: account_id} = socket.assigns.principal

    if on_roster?(workspace_id, account_id) do
      :ok = PubSub.subscribe(:apsu, :notices)
      {:ok, %{build: OneiroiWeb.ClientBuild.id()}, assign(socket, :workspace_id, workspace_id)}
    else
      {:error, %{reason: "not a member"}}
    end
  end

  @impl Phoenix.Channel
  def handle_info({:oneiroi, _topic, _payload, _trace} = envelope, socket) do
    workspace_id = socket.assigns.workspace_id

    case PubSub.receive(envelope) do
      {^workspace_id, %{stream: stream} = notice} when stream in @streams ->
        if on_roster?(workspace_id, socket.assigns.principal.account_id) do
          push(socket, "notice", notice)
          {:noreply, socket}
        else
          {:stop, :normal, socket}
        end

      _other ->
        {:noreply, socket}
    end
  end

  # A witness on the roster of an open or archived workspace; a removed
  # one has nobody to tell.
  defp on_roster?(workspace_id, account_id) do
    with true <- Regex.match?(@uuid, workspace_id),
         %{state: state} when state != "removed" <- Oneiroi.Gaia.workspace(workspace_id) do
      Enum.any?(
        Oneiroi.Gaia.workspace_members(workspace_id),
        &(&1.kind == "witness" and &1.id == account_id)
      )
    else
      _none -> false
    end
  end
end
