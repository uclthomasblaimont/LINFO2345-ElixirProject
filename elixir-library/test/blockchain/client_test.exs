defmodule Blockchain.ClientTest do
  use ExUnit.Case, async: true

  alias Blockchain.Client
  alias Blockchain.Transaction
  alias ElixirLibrary.Crypto

  setup do
    {alice_pub, alice_priv} = Crypto.generate_keypair()
    {bob_pub, _bob_priv} = Crypto.generate_keypair()

    %{
      keys: {alice_pub, alice_priv},
      alice_pub: alice_pub,
      alice: Transaction.address(alice_pub),
      bob: Transaction.address(bob_pub)
    }
  end

  test "generate and submit a signed transaction", ctx do
    client = Client.start_link(self(), ctx.keys, [ctx.alice, ctx.bob], interval: 10, amount: 5)

    # Attend pdt max 1000 ms qu'un msg correspondant arrive
    assert_receive {:submit_transaction, tx}, 1000

    assert tx.from == ctx.alice_pub
    assert tx.to == ctx.bob
    assert tx.amount == 5
    assert tx.nonce == 1

    assert Transaction.check_format(tx) == :ok
    assert Transaction.valid_signature?(tx)

    Client.stop(client)
  end

  test "increment the nonce for each transaction", ctx do
    client = Client.start_link(self(), ctx.keys, [ctx.alice, ctx.bob], interval: 10)

    assert_receive {:submit_transaction, tx1}, 1000
    assert_receive {:submit_transaction, tx2}, 1000
    assert_receive {:submit_transaction, tx3}, 1000

    assert tx1.nonce == 1
    assert tx2.nonce == 2
    assert tx3.nonce == 3

    Client.stop(client)
  end

  test "do not generate transactions without recipients", ctx do
    client = Client.start_link(self(), ctx.keys, [ctx.alice], interval: 10)

    refute_receive {:submit_transaction, _tx}, 100

    Client.stop(client)
  end

  test "stop the client", ctx do
    client = Client.start_link(self(), ctx.keys, [ctx.alice, ctx.bob], interval: 10)

    assert Process.alive?(client)

    assert Client.stop(client) == :ok

    refute Process.alive?(client)
  end

  test "stop when the core terminates", ctx do
    core =
      spawn(fn ->
        receive do
          :stop -> :ok
        end
      end)

    client = Client.start_link(core, ctx.keys, [ctx.alice, ctx.bob])

    ref = Process.monitor(client)

    send(core, :stop)

    assert_receive {:DOWN, ^ref, :process, ^client, :normal}, 1000

    refute Process.alive?(client)
  end
end
