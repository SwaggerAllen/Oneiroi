defmodule OneiroiWeb.ChannelCase do
  @moduledoc """
  The case for tests that drive a channel in process, on the sandbox
  `Oneiroi.DataCase.sandbox/1` checks out (conventions §17).
  """
  use ExUnit.CaseTemplate

  # Its own boundary, as `OneiroiWeb.ConnCase` is, so it can reach the
  # sandbox's setup; the web layer never depends on it.
  use Boundary, top_level?: true, deps: [OneiroiWeb, Oneiroi.DataCase, Phoenix]

  setup tags do
    Oneiroi.DataCase.sandbox(tags)
  end

  using do
    quote do
      import Phoenix.ChannelTest
      import OneiroiWeb.ChannelCase

      @endpoint OneiroiWeb.Endpoint
    end
  end
end
