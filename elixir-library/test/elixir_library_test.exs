defmodule ElixirLibraryTest do
  @moduledoc """
  Top-level smoke test: the public API modules and functions documented in
  DESIGN.md §4.2 actually exist with the documented arities. Behavior for
  each is covered in its own `test/elixir_library/*_test.exs` file.
  """

  use ExUnit.Case, async: true
  doctest ElixirLibrary

  test "the documented public API modules and functions exist" do
    # function_exported?/3 doesn't load a module on its own (only
    # Code.ensure_loaded/1 does), and nothing else guarantees these
    # modules are loaded before this particular test runs.
    Code.ensure_loaded!(ElixirLibrary.ExperimentController)
    Code.ensure_loaded!(ElixirLibrary.DistributionEmulator)
    Code.ensure_loaded!(ElixirLibrary.Peer)

    assert function_exported?(ElixirLibrary.ExperimentController, :run, 6)
    assert function_exported?(ElixirLibrary.ExperimentController, :plan_crashes, 5)
    assert function_exported?(ElixirLibrary.DistributionEmulator, :send_m, 2)
    assert function_exported?(ElixirLibrary.DistributionEmulator, :coordinate, 1)
    assert function_exported?(ElixirLibrary.Peer, :node_id, 0)
    assert function_exported?(ElixirLibrary.Peer, :node_name, 0)
    assert function_exported?(ElixirLibrary.Peer, :finish, 3)
  end
end
