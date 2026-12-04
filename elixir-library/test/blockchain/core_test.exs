defmodule Blockchain.CoreTest do
  use ExUnit.Case, async: true

  alias Blockchain.Core
  alias Blockchain.Block
  alias Blockchain.Chain, as: BlockTree
  alias Blockchain.Transaction
  alias Blockchain.WorldState
  alias Blockchain.Mempool
  alias Blockchain.Gossip

  alias ElixirLibrary.Crypto

  setup do
    {alice_pub, alice_priv} = Crypto.generate_keypair()
    {bob_pub, _bob_priv} = Crypto.generate_keypair()

    alice = Transaction.address(alice_pub)
    bob = Transaction.address(bob_pub)

    genesis = WorldState.new([alice, bob], 100)

    core = spawn(&Core.core_loop/0)

    config = %{
      genesis: genesis,
      target: Block.target(0),
      max_size: 10,
      peers: [core],
      fanout: 3,
      htl_init: 3,
      ae_interval: 100
    }

    send(core, {:init, config})

    on_exit(fn ->
      if Process.alive?(core) do
        Process.exit(core, :kill)
      end
    end)

    %{
      core: core,
      genesis: genesis,
      alice_pub: alice_pub,
      alice_priv: alice_priv,
      alice: alice,
      bob: bob
    }
  end

  # Retrieve the current state from the Core.
  defp get_state(core) do
    send(core, {:get_state, self()})

    assert_receive {:core_state, ^core, state}, 1000

    state
  end

  defp create_tx(ctx, amount, nonce) do
    Transaction.new(
      ctx.alice_pub,
      ctx.alice_priv,
      ctx.bob,
      amount,
      nonce
    )
  end

  test "initialize the core", ctx do
    state = get_state(ctx.core)

    assert Mempool.size(state.mempool) == 0
    assert Gossip.hashes(state.gossip) == []
    assert BlockTree.height(state.tree) == 0

    assert BlockTree.last_state(state.tree) == ctx.genesis
  end

  test "accept a valid local transaction", ctx do
    tx = create_tx(ctx, 20, 1)

    send(ctx.core, {:submit_transaction, tx})

    state = get_state(ctx.core)
    hash = Transaction.hash(tx)

    assert Mempool.contains?(state.mempool, hash)
    assert Gossip.known?(state.gossip, hash)

    # A pending transaction must not modify the world state.
    assert BlockTree.last_state(state.tree) == ctx.genesis
  end

  test "reject duplicate transactions", ctx do
    tx = create_tx(ctx, 20, 1)

    send(ctx.core, {:submit_transaction, tx})
    send(ctx.core, {:submit_transaction, tx})

    state = get_state(ctx.core)

    assert Mempool.size(state.mempool) == 1
    assert length(Gossip.hashes(state.gossip)) == 1
  end

  test "reject an invalid transaction before gossiping", ctx do
    tx = create_tx(ctx, 150, 1)

    send(ctx.core, {:submit_transaction, tx})

    state = get_state(ctx.core)

    assert Mempool.size(state.mempool) == 0
    assert Gossip.hashes(state.gossip) == []
  end

  test "accept a transaction received through gossip", ctx do
    tx = create_tx(ctx, 20, 1)

    send(ctx.core, {:gossip_item, self(), tx, 0})

    state = get_state(ctx.core)
    hash = Transaction.hash(tx)

    assert Mempool.contains?(state.mempool, hash)
    assert Gossip.known?(state.gossip, hash)
  end

  test "accept a valid block and remove confirmed transaction", ctx do
    tx = create_tx(ctx, 20, 1)

    send(ctx.core, {:submit_transaction, tx})

    block = Block.candidate(Block.genesis(), [tx], 1)

    send(ctx.core, {:gossip_item, self(), block, 0})

    state = get_state(ctx.core)
    world_state = BlockTree.last_state(state.tree)

    assert BlockTree.height(state.tree) == 1

    assert WorldState.get_balance(world_state, ctx.alice) == 80
    assert WorldState.get_balance(world_state, ctx.bob) == 120

    refute Mempool.contains?(state.mempool, Transaction.hash(tx))

    assert Gossip.known?(state.gossip, Block.block_hash(block))
  end
end
