defmodule Blockchain.WorldStateTest do
  use ExUnit.Case, async: true

  alias Blockchain.Transaction
  alias Blockchain.WorldState
  alias ElixirLibrary.Crypto

  setup do
    {alice_pub, alice_priv} = Crypto.generate_keypair()
    {bob_pub, bob_priv} = Crypto.generate_keypair()

    alice = Transaction.address(alice_pub)
    bob = Transaction.address(bob_pub)

    state = WorldState.new([alice, bob], 100)

    %{
      state: state,
      alice: alice,
      bob: bob,
      alice_pub: alice_pub,
      alice_priv: alice_priv,
      bob_pub: bob_pub,
      bob_priv: bob_priv
    }
  end

  # T1 : initialisation ok ?
  test "initialize the world state", ctx do
    assert WorldState.get_balance(ctx.state, ctx.alice) == 100
    assert WorldState.get_balance(ctx.state, ctx.bob) == 100
    assert WorldState.get_nonce(ctx.state, ctx.alice) == 0
  end

  # T2 : transfert et immutabilité du state
  test "apply a valid transaction", ctx do
    tx =
      Transaction.new(
        ctx.alice_pub,
        ctx.alice_priv,
        ctx.bob,
        20,
        1
      )

    assert {:ok, state} = WorldState.apply_tx(ctx.state, tx)

    assert WorldState.get_balance(state, ctx.alice) == 80
    assert WorldState.get_balance(state, ctx.bob) == 120
    assert WorldState.get_nonce(state, ctx.alice) == 1
    assert WorldState.get_nonce(state, ctx.bob) == 0

    # The original state remains unchanged.
    assert WorldState.get_balance(ctx.state, ctx.alice) == 100
  end

  # T3 : solde insuffisante
  test "reject insufficient balance", ctx do
    tx =
      Transaction.new(
        ctx.alice_pub,
        ctx.alice_priv,
        ctx.bob,
        150,
        1
      )

    assert WorldState.apply_tx(ctx.state, tx) == {:error, :insufficient_balance}
  end

  # T4: authenticité de la signature
  test "reject an invalid signature", ctx do
    tx =
      Transaction.new(
        ctx.alice_pub,
        ctx.alice_priv,
        ctx.bob,
        20,
        1
      )

    invalid_tx = %{tx | amount: 50}

    assert WorldState.apply_tx(ctx.state, invalid_tx) == {:error, :invalid_signature}
  end

  # T5: protection contre le replay
  test "reject a replayed transaction", ctx do
    tx =
      Transaction.new(
        ctx.alice_pub,
        ctx.alice_priv,
        ctx.bob,
        20,
        1
      )

    {:ok, state} = WorldState.apply_tx(ctx.state, tx)

    assert WorldState.apply_tx(state, tx) == {:error, :invalid_nonce}
  end

  # T6 : respect du nonce NON FIFO -> a modif si on fait le bonus !
  test "accept a nonce greater than the last nonce", ctx do
    tx =
      Transaction.new(
        ctx.alice_pub,
        ctx.alice_priv,
        ctx.bob,
        20,
        5
      )

    assert {:ok, state} = WorldState.apply_tx(ctx.state, tx)
    assert WorldState.get_nonce(state, ctx.alice) == 5
  end

  # T7: conservation des tokens lors d'un auto-transfert
  test "self-transfer preserves the balance", ctx do
    tx =
      Transaction.new(
        ctx.alice_pub,
        ctx.alice_priv,
        ctx.alice,
        20,
        1
      )

    assert {:ok, state} = WorldState.apply_tx(ctx.state, tx)

    assert WorldState.get_balance(state, ctx.alice) == 100
    assert WorldState.get_nonce(state, ctx.alice) == 1
  end

  # T8 : replay ordonné
  test "replay several valid transactions in order", ctx do
    tx1 =
      Transaction.new(
        ctx.alice_pub,
        ctx.alice_priv,
        ctx.bob,
        20,
        1
      )

    tx2 =
      Transaction.new(
        ctx.bob_pub,
        ctx.bob_priv,
        ctx.alice,
        10,
        1
      )

    assert {:ok, state} = WorldState.apply_txs(ctx.state, [tx1, tx2])

    assert WorldState.get_balance(state, ctx.alice) == 90
    assert WorldState.get_balance(state, ctx.bob) == 110
  end

  # T9 : protection contre double dépense
  test "reject double spending during replay", ctx do
    tx1 =
      Transaction.new(
        ctx.alice_pub,
        ctx.alice_priv,
        ctx.bob,
        80,
        1
      )

    tx2 =
      Transaction.new(
        ctx.alice_pub,
        ctx.alice_priv,
        ctx.bob,
        80,
        2
      )

    assert WorldState.apply_txs(ctx.state, [tx1, tx2]) == {:error, :insufficient_balance}
  end
end
