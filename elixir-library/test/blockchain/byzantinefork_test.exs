defmodule Blockchain.ByzantineForkTest do
  use ExUnit.Case, async: true

  alias ElixirLibrary.Crypto
  alias Blockchain.{Block, Byzantine, Chain, Transaction, WorldState}

  # attacker, victim and an honest account, 100 tokens each
  setup do
    {a_pub, a_priv} = Crypto.generate_keypair()
    {v_pub, _} = Crypto.generate_keypair()
    {h_pub, _} = Crypto.generate_keypair()
    [attacker, victim, honest] = Enum.map([a_pub, v_pub, h_pub], &Transaction.address/1)
    state = WorldState.new([attacker, victim, honest], 100)

    # target(0): every block passes the PoW, no mining needed in tests
    %{pub: a_pub, priv: a_priv, attacker: attacker, victim: victim,
      chain: Chain.new(state, Block.target(0), 10)}
  end

  # ---------- pure decisions ----------

  test "fork_txs: two valid txs with the same nonce, to the victim and back to the attacker", c do
    {t1, t2} = Byzantine.fork_txs(c.pub, c.priv, c.victim, c.attacker, 1)
    assert t1.to == c.victim and t2.to == c.attacker
    assert t1.nonce == t2.nonce
    assert Transaction.valid_signature?(t1) and Transaction.valid_signature?(t2)
  end


end
