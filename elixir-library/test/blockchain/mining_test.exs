defmodule Blockchain.MiningTest do
  use ExUnit.Case, async: true

  alias Blockchain.Block
  alias Blockchain.Mining

  test "mine a valid block with difficulty zero" do
    candidate = Block.candidate(Block.genesis(), [], 1)
    target = Block.target(0)

    {_pid, ref} = Mining.start(self(), candidate, target, 5)

    assert_receive {:mined_block, ^ref, block}, 1000

    assert block.nonce == 0
    assert block == candidate
    assert Block.pow_ok?(block, target)
  end

  test "increment the nonce until a valid block is found" do
    candidate = Block.candidate(Block.genesis(), [], 1)
    target = Block.target(4)

    # Find a starting nonce that does not satisfy the PoW.
    # iterate génère une suite d'entier (de 0 à n+1) puis Enum.find s'arrete au 1er nonce invalide (qui ne satisfait pas PoW)
    invalid_nonce =
      Stream.iterate(0, fn n -> n + 1 end)
      |> Enum.find(fn nonce ->
        block = Block.with_nonce(candidate, nonce)
        not Block.pow_ok?(block, target)
      end)

    candidate = Block.with_nonce(candidate, invalid_nonce)

    {_pid, ref} = Mining.start(self(), candidate, target, 1)

    assert_receive {:mined_block, ^ref, block}, 5000

    assert block.nonce > invalid_nonce
    assert Block.pow_ok?(block, target)
    assert block.parent == candidate.parent
    assert block.txs == candidate.txs
  end

  test "stop an ongoing mining job" do
    candidate = Block.candidate(Block.genesis(), [], 1)

    {pid, ref} = Mining.start(self(), candidate, Block.target(0), 10_000)

    monitor = Process.monitor(pid)

    Mining.stop({pid, ref})

    assert_receive {:DOWN, ^monitor, :process, ^pid, :normal}, 1000

    refute_receive {:mined_block, ^ref, _block}, 50
  end

  test "stop mining when the core terminates" do
    core =
      spawn(fn ->
        receive do
          :stop -> :ok
        end
      end)

    candidate = Block.candidate(Block.genesis(), [], 1)

    {pid, _ref} = Mining.start(core, candidate, Block.target(0), 10_000)

    monitor = Process.monitor(pid)

    send(core, :stop)

    assert_receive {:DOWN, ^monitor, :process, ^pid, :normal}, 1000
  end
end
