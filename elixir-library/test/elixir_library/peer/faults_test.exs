defmodule ElixirLibrary.Peer.FaultsTest do
  @moduledoc """
  `Faults` is a plain struct with no behavior of its own (DESIGN.md §5.2)
  -- these tests just pin its default shape.
  """

  use ExUnit.Case, async: true

  alias ElixirLibrary.Peer.Faults

  test "defaults to no crash and 0% loss" do
    assert %Faults{} == %Faults{crash_at: nil, crash_after_sends: nil, loss_rate: 0}
  end

  test "fields can be set independently" do
    faults = %Faults{crash_at: 500, crash_after_sends: 3, loss_rate: 25}
    assert faults.crash_at == 500
    assert faults.crash_after_sends == 3
    assert faults.loss_rate == 25
  end
end
