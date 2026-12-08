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

  test "accept a block after receiving its missing parent", ctx do
    b1 = Block.candidate(Block.genesis(), [], 1)
    b2 = Block.candidate(b1, [], 2)

    # Receive the child before its parent.
    send(ctx.core, {:gossip_item, self(), b2, 0})

    state = get_state(ctx.core)

    assert BlockTree.height(state.tree) == 0
    refute Gossip.known?(state.gossip, Block.block_hash(b2))

    # Receive the parent.
    send(ctx.core, {:gossip_item, self(), b1, 0})

    # Receive the child again.
    send(ctx.core, {:gossip_item, self(), b2, 0})

    state = get_state(ctx.core)

    assert BlockTree.height(state.tree) == 2
    assert Gossip.known?(state.gossip, Block.block_hash(b2))
  end

  test "restore transactions that become valid after a fork", ctx do
    tx1 = create_tx(ctx, 20, 1)
    tx2 = create_tx(ctx, 30, 1)

    send(ctx.core, {:submit_transaction, tx1})
    send(ctx.core, {:submit_transaction, tx2})

    # The first branch confirms tx2 and invalidates tx1.
    b1 = Block.candidate(Block.genesis(), [tx2], 1)

    send(ctx.core, {:gossip_item, self(), b1, 0})

    state = get_state(ctx.core)

    assert Mempool.size(state.mempool) == 0
    # The deferred transactions are stored for later revalidation (FIFO)
    assert map_size(state.deferred_txs) == 1
    assert Map.has_key?(state.deferred_txs, Transaction.hash(tx1))

    # A competing branch has the same height.
    b1_alt = Block.candidate(Block.genesis(), [], 2)

    send(ctx.core, {:gossip_item, self(), b1_alt, 0})

    state = get_state(ctx.core)

    assert BlockTree.last(state.tree) == Block.block_hash(b1)

    # The competing branch becomes strictly longer.
    b2_alt = Block.candidate(b1_alt, [], 2)

    send(ctx.core, {:gossip_item, self(), b2_alt, 0})

    state = get_state(ctx.core)

    assert BlockTree.last(state.tree) == Block.block_hash(b2_alt)
    assert BlockTree.last_state(state.tree) == ctx.genesis

    assert Mempool.contains?(state.mempool, Transaction.hash(tx1))
    assert Mempool.contains?(state.mempool, Transaction.hash(tx2))

    assert Mempool.size(state.mempool) == 2
    assert map_size(state.deferred_txs) == 0

    # Only ONE of the conflicting transactions can be mined : FIFO
    selected = Mempool.select(state.mempool, ctx.genesis, 10)

    assert length(selected) == 1
    assert hd(selected) in [tx1, tx2]
  end

  # FIFO : accepter les transactions reçues par gossip dans le désordre, mais ne pas les sélectionner
  # pour le bloc tant que la transaction précédente n'est pas présente (FIFO marche pas uniqmt avec WorldState)
  test "accept and retain out-of-order gossip transactions", ctx do
    tx1 = create_tx(ctx, 20, 1)
    tx2 = create_tx(ctx, 30, 2)

    send(ctx.core, {:gossip_item, self(), tx2, 0})

    state = get_state(ctx.core)

    assert Mempool.contains?(state.mempool, Transaction.hash(tx2))
    assert Gossip.known?(state.gossip, Transaction.hash(tx2))

    world_state = BlockTree.last_state(state.tree)

    assert Mempool.select(state.mempool, world_state, 10) == []

    send(ctx.core, {:gossip_item, self(), tx1, 0})

    state = get_state(ctx.core)

    assert Mempool.select(state.mempool, world_state, 10) ==
             [tx1, tx2]
  end
end
