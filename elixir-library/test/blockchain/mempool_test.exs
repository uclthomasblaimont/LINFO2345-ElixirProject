defmodule Blockchain.MempoolTest do
  use ExUnit.Case, async: true

  alias Blockchain.Mempool
  alias Blockchain.Transaction
  alias Blockchain.WorldState
  alias ElixirLibrary.Crypto

  setup do
    {alice_pub, alice_priv} = Crypto.generate_keypair()
    {bob_pub, bob_priv} = Crypto.generate_keypair()

    alice = Transaction.address(alice_pub)
    bob = Transaction.address(bob_pub)

    %{
      pool: Mempool.new(),
      state: WorldState.new([alice, bob], 100),
      alice: alice,
      bob: bob,
      alice_pub: alice_pub,
      alice_priv: alice_priv,
      bob_pub: bob_pub,
      bob_priv: bob_priv
    }
  end

  # Helper to create signed transactions from Alice.
  defp create_tx(ctx, amount, nonce) do
    Transaction.new(
      ctx.alice_pub,
      ctx.alice_priv,
      ctx.bob,
      amount,
      nonce
    )
  end

  test "initialize an empty mempool", ctx do
    assert Mempool.size(ctx.pool) == 0
  end

  test "add and retrieve a valid transaction", ctx do
    tx = create_tx(ctx, 20, 1)
    hash = Transaction.hash(tx)

    assert {:ok, pool} = Mempool.add(ctx.pool, ctx.state, tx)

    assert Mempool.size(pool) == 1
    assert Mempool.contains?(pool, hash)
    assert Mempool.get(pool, hash) == tx

    # Adding a pending transaction does not modify balances.
    assert WorldState.get_balance(ctx.state, ctx.alice) == 100
    assert Mempool.size(ctx.pool) == 0
  end

  test "reject duplicate transactions", ctx do
    tx = create_tx(ctx, 20, 1)

    {:ok, pool} = Mempool.add(ctx.pool, ctx.state, tx)

    assert Mempool.add(pool, ctx.state, tx) == {:error, :duplicate_transaction}
  end

  test "reject an invalid transaction", ctx do
    tx = create_tx(ctx, 150, 1)

    assert Mempool.add(ctx.pool, ctx.state, tx) == {:error, :insufficient_balance}
  end

  test "reject a forged transaction", ctx do
    tx = create_tx(ctx, 20, 1)
    forged_tx = %{tx | amount: 50}

    assert Mempool.add(ctx.pool, ctx.state, forged_tx) == {:error, :invalid_signature}
  end

  test "remove a transaction", ctx do
    tx = create_tx(ctx, 20, 1)

    {:ok, pool} = Mempool.add(ctx.pool, ctx.state, tx)

    pool = Mempool.remove(pool, Transaction.hash(tx))

    assert Mempool.size(pool) == 0
  end

  test "remove confirmed transactions", ctx do
    tx1 = create_tx(ctx, 20, 1)
    tx2 = create_tx(ctx, 30, 2)

    {:ok, pool} = Mempool.add(ctx.pool, ctx.state, tx1)
    {:ok, pool} = Mempool.add(pool, ctx.state, tx2)

    pool = Mempool.remove_txs(pool, [tx1])

    assert Mempool.size(pool) == 1
    assert Mempool.contains?(pool, Transaction.hash(tx2))
  end

  test "respect the maximum block size", ctx do
    tx1 = create_tx(ctx, 10, 1)
    tx2 = create_tx(ctx, 20, 2)
    tx3 = create_tx(ctx, 30, 3)

    {:ok, pool} = Mempool.add(ctx.pool, ctx.state, tx1)
    {:ok, pool} = Mempool.add(pool, ctx.state, tx2)
    {:ok, pool} = Mempool.add(pool, ctx.state, tx3)

    selected = Mempool.select(pool, ctx.state, 2)

    assert selected == [tx1, tx2]
    assert Mempool.size(pool) == 3
  end

  test "prevent double spending during selection", ctx do
    tx1 = create_tx(ctx, 80, 1)
    tx2 = create_tx(ctx, 80, 2)

    {:ok, pool} = Mempool.add(ctx.pool, ctx.state, tx1)
    {:ok, pool} = Mempool.add(pool, ctx.state, tx2)

    selected = Mempool.select(pool, ctx.state, 10)

    assert selected == [tx1]

    assert {:ok, _state} = WorldState.apply_txs(ctx.state, selected)
  end

  test "select nothing when the maximum size is zero", ctx do
    tx = create_tx(ctx, 20, 1)

    {:ok, pool} = Mempool.add(ctx.pool, ctx.state, tx)

    assert Mempool.select(pool, ctx.state, 0) == []
  end

  test "revalidate after the world state changes", ctx do
    tx1 = create_tx(ctx, 80, 1)
    tx2 = create_tx(ctx, 80, 2)

    {:ok, pool} = Mempool.add(ctx.pool, ctx.state, tx1)
    {:ok, pool} = Mempool.add(pool, ctx.state, tx2)

    {:ok, state} = WorldState.apply_tx(ctx.state, tx1)

    pool = Mempool.revalidate(pool, state)

    assert Mempool.size(pool) == 0
  end

  test "restore abandoned transactions after a fork", ctx do
    abandoned_tx = create_tx(ctx, 20, 1)

    confirmed_tx =
      Transaction.new(
        ctx.bob_pub,
        ctx.bob_priv,
        ctx.alice,
        10,
        1
      )

    {:ok, pool} = Mempool.add(ctx.pool, ctx.state, confirmed_tx)

    {:ok, new_state} = WorldState.apply_tx(ctx.state, confirmed_tx)

    pool =
      Mempool.reconcile(
        pool,
        new_state,
        [abandoned_tx],
        [confirmed_tx]
      )

    assert Mempool.size(pool) == 1

    assert Mempool.contains?(pool, Transaction.hash(abandoned_tx))

    refute Mempool.contains?(pool, Transaction.hash(confirmed_tx))
  end

  # Modif FIFO : transactions concurrentes
  test "do not restore an invalid abandoned transaction", ctx do
    abandoned_tx = create_tx(ctx, 80, 1)
    confirmed_tx = create_tx(ctx, 90, 1)

    {:ok, new_state} = WorldState.apply_tx(ctx.state, confirmed_tx)

    pool =
      Mempool.reconcile(
        ctx.pool,
        new_state,
        [abandoned_tx],
        [confirmed_tx]
      )

    assert Mempool.size(pool) == 0
  end

  # FIFO order: réception dans le désordre
  test "keep out-of-order transactions until missing nonces arrive", ctx do
    tx1 = create_tx(ctx, 10, 1)
    tx2 = create_tx(ctx, 20, 2)
    tx3 = create_tx(ctx, 30, 3)

    {:ok, pool} = Mempool.add(ctx.pool, ctx.state, tx3)

    assert Mempool.size(pool) == 1
    assert Mempool.select(pool, ctx.state, 10) == []

    {:ok, pool} = Mempool.add(pool, ctx.state, tx2)

    assert Mempool.size(pool) == 2
    assert Mempool.select(pool, ctx.state, 10) == []

    {:ok, pool} = Mempool.add(pool, ctx.state, tx1)

    assert Mempool.select(pool, ctx.state, 10) == [tx1, tx2, tx3]
  end

  # FIFO order: attendre malgré un chgmt d'état
  test "preserve future nonces during mempool revalidation", ctx do
    tx3 = create_tx(ctx, 30, 3)

    {:ok, pool} = Mempool.add(ctx.pool, ctx.state, tx3)

    pool = Mempool.revalidate(pool, ctx.state)

    assert Mempool.contains?(pool, Transaction.hash(tx3))
    assert Mempool.select(pool, ctx.state, 10) == []
  end
end
