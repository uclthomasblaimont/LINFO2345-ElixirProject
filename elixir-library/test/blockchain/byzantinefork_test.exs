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

  test "should_publish?: strictly longer AND T1 has k confirmations" do
    # T1 in public block 7, k = 2
    refute Byzantine.publish?(9, 8, nil, 2)   # T1 not yet in the public chain
    refute Byzantine.publish?(8, 7, 7, 2)     # only 1 confirmation
    refute Byzantine.publish?(8, 8, 7, 2)     # tie: honest nodes would not switch
    assert Byzantine.publish?(9, 8, 7, 2)     # longer and 2 confirmations
    refute Byzantine.publish?(9, 8, 7, 3)     # k = 3 needs one more block
  end

  test "give_up?: public chain max_lag blocks ahead" do
    refute Byzantine.give_up?(7, 10, 4)
    assert Byzantine.give_up?(7, 11, 4)
    refute Byzantine.give_up?(9, 8, 4)               # attacker ahead
  end

  # ---------- the rewrite itself, on a real Chain ----------

  test "a longer private chain rewrites the public one: T1 is undone, T2 is applied", c do
    {t1, t2} = Byzantine.fork_txs(c.pub, c.priv, c.victim, c.attacker, 1)
    g = Block.genesis()

    # public chain: g -> p1 [T1] -> p2          (T1 has 2 confirmations)
    p1 = Block.candidate(g, [t1], 1)
    p2 = Block.candidate(p1, [], 2)
    {:ok, chain, _} = Chain.add_block(c.chain, p1)
    {:ok, chain, _} = Chain.add_block(chain, p2)
    assert WorldState.get_balance(Chain.last_state(chain), c.victim) == 110

    # private chain from g: q1 [T2] -> q2 -> q3   (one block longer)
    q1 = Block.candidate(g, [t2], 3)
    q2 = Block.candidate(q1, [], 3)
    q3 = Block.candidate(q2, [], 3)

    # published in order: q1 and q2 do not beat the public chain (shorter or tie)...
    assert {:ok, chain, :side_branch} = Chain.add_block(chain, q1)
    assert {:ok, chain, :side_branch} = Chain.add_block(chain, q2)
    # ...q3 makes it strictly longer: honest nodes switch and T1 is rolled back
    assert {:ok, chain, {:new_bB, rolled_back, applied}} = Chain.add_block(chain, q3)
    assert t1 in rolled_back
    assert t2 in applied

    # double spend undone: the victim is back to 100, the attacker kept its tokens
    s = Chain.last_state(chain)
    assert WorldState.get_balance(s, c.victim) == 100
    assert WorldState.get_balance(s, c.attacker) == 100
    assert Chain.height(chain) == 3
  end

  test "a private chain that is not longer does not rewrite anything", c do
    {t1, t2} = Byzantine.fork_txs(c.pub, c.priv, c.victim, c.attacker, 1)
    g = Block.genesis()
    p1 = Block.candidate(g, [t1], 1)
    p2 = Block.candidate(p1, [], 2)
    q1 = Block.candidate(g, [t2], 3)
    q2 = Block.candidate(q1, [], 3)

    {:ok, chain, _} = Chain.add_block(c.chain, p1)
    {:ok, chain, _} = Chain.add_block(chain, p2)
    {:ok, chain, :side_branch} = Chain.add_block(chain, q1)
    {:ok, chain, :side_branch} = Chain.add_block(chain, q2)   # tie: first received is kept

    assert Chain.last(chain) == Block.block_hash(p2)
    assert WorldState.get_balance(Chain.last_state(chain), c.victim) == 110
  end
end
