defmodule Blockchain.BlockchainTest do
  use ExUnit.Case, async: true
  alias Blockchain.Chain
  alias Blockchain.Block
  alias Blockchain.Transaction
  alias Blockchain.WorldState
  alias ElixirLibrary.Crypto

  setup do
    {p1_pub, p1_priv} = Crypto.generate_keypair()
    {p2_pub, p2_priv} = Crypto.generate_keypair()

    p1 = Transaction.address(p1_pub)
    p2 = Transaction.address(p2_pub)

    state_start = WorldState.new([p1, p2], 100)
    chain = Chain.new(state_start, Block.target(0), 10)

    tx1 = Transaction.new(p1_pub, p1_priv, p2, 10, 1)
    tx2 = Transaction.new(p1_pub, p1_priv, p2, 20, 2)
    tx3 = Transaction.new(p2_pub, p2_priv, p1, 5, 1)
    tx4 = Transaction.new(p2_pub, p2_priv, p1, 10, 2)
    tx5 = Transaction.new(p1_pub, p1_priv, p2, 10, 2)

    %{
      chain: chain,
      state_start: state_start,
      genesis: Block.genesis(),
      tx1: tx1,
      tx2: tx2,
      tx3: tx3,
      tx4: tx4,
      tx5: tx5,
      p1: p1,
      p2: p2
    }
  end

  test "start of the blockchain", %{chain: chain, genesis: genesis, state_start: state_start} do
    hash0 = Block.block_hash(genesis)
    assert Chain.height(chain) == 0
    assert Chain.last(chain) == hash0
    assert Chain.last_block(chain) == genesis
    assert Chain.last_state(chain) == state_start
    assert Chain.has_hash?(chain, hash0)
    assert Chain.get_hash(chain, hash0) == genesis
  end

  test "get_hash renvoie nil pour un bloc inconnu", %{chain: chain} do
    refute Chain.has_hash?(chain, <<1::256>>)
    assert Chain.get_hash(chain, <<1::256>>) == nil
    refute Chain.has_hash?(chain, <<2::256>>)
    assert Chain.get_hash(chain, <<2::256>>) == nil
  end

  test "valid sends back the world state after the block", chain do
    b1 = Block.candidate(chain.genesis, [chain.tx1], 1)
    assert {:ok, sigma} = Chain.valid(chain.chain, b1)
    assert WorldState.get_balance(sigma, chain.p1) == 90
    assert WorldState.get_balance(sigma, chain.p2) == 110
  end

  test "un bloc qui prolonge la tip devient la nouvelle tip", c do
    b1 = Block.candidate(c.genesis, [c.tx2], 1)

    # ?? :  Ici faudrait pas check avec ^tx plutot ??? prcq on souhaite retrouver une transaction précise nan ?
    assert {:ok, chain, {:new_bB, [], [tx]}} = Chain.add_block(c.chain, b1)
    assert tx == c.tx2
    assert Chain.height(chain) == 1
    assert Chain.last(chain) == Block.block_hash(b1)
    assert WorldState.get_balance(Chain.last_state(chain), c.p1) == 80
    assert WorldState.get_balance(Chain.last_state(chain), c.p1) != 90
    assert WorldState.get_balance(Chain.last_state(chain), c.p2) == 120
    assert WorldState.get_balance(Chain.last_state(chain), c.p2) != 110
  end

  test "deux blocs à la suite", c do
    b1 = Block.candidate(c.genesis, [c.tx1], 1)
    b2 = Block.candidate(b1, [c.tx2], 1)

    {:ok, chain, tx} = Chain.add_block(c.chain, b1)
    assert {:ok, chain, {:new_bB, [], [tx]}} = Chain.add_block(chain, b2)
    assert tx == c.tx2
    assert Chain.height(chain) == 2
    assert WorldState.get_balance(Chain.last_state(chain), c.p1) == 70
  end

  test "trois blocs à la suite", c do
    b1 = Block.candidate(c.genesis, [c.tx1], 1)
    b2 = Block.candidate(b1, [c.tx2], 1)
    b3 = Block.candidate(b2, [c.tx3], 1)

    {:ok, chain, tx} = Chain.add_block(c.chain, b1)
    assert {:ok, chain, {:new_bB, [], [tx]}} = Chain.add_block(chain, b2)
    assert {:ok, chain, {:new_bB, [], [tx]}} = Chain.add_block(chain, b3)
    assert tx == c.tx3
    assert Chain.height(chain) == 3
    assert WorldState.get_balance(Chain.last_state(chain), c.p1) == 75
  end

  # add block test

  test "bloc déjà présent ", c do
    b1 = Block.candidate(c.genesis, [c.tx1], 1)
    {:ok, chain, _} = Chain.add_block(c.chain, b1)
    assert Chain.add_block(chain, b1) == {:error, :block_already_present}
  end

  test "block avec un parent inconnu", c do
    b1 = Block.candidate(c.genesis, [c.tx1], 1)
    b2 = Block.candidate(b1, [], 1)
    assert Chain.add_block(c.chain, b2) == {:error, :unknown_parent}
  end

  test "block avec une mauvaise hauteur", c do
    b1 = Block.candidate(c.genesis, [], 1)
    assert Chain.add_block(c.chain, %{b1 | height: 5}) == {:error, :wrong_height}
  end

  test "avec une mauvaise pow ; égale à 0", c do
    hard = Chain.new(c.state_start, 0, 10)
    b1 = Block.candidate(c.genesis, [], 1)
    assert Chain.add_block(hard, b1) == {:error, :invalid_pow}
  end

  test "un petit block avec bcp de transactions", c do
    # max_size = 1
    small_block = Chain.new(c.state_start, Block.target(0), 1)
    b1 = Block.candidate(c.genesis, [c.tx1, c.tx2, c.tx3], 1)
    assert Chain.add_block(small_block, b1) == {:error, :too_many_txs}
  end

  test "un bloc avec une transaction falsifiée est refusé", c do
    bad = %{c.tx1 | amount: 999}
    b1 = Block.candidate(c.genesis, [bad], 1)
    assert {:error, _} = Chain.add_block(c.chain, b1)
  end

  test "des données corrompues sont refusées sans crash", c do
    assert Chain.add_block(c.chain, :foo) == {:error, :not_a_block}
    b1 = Block.candidate(c.genesis, [], 1)
    b2 = Block.candidate(b1, [], 1)
    assert Chain.add_block(c.chain, %{b1 | txs: [:foo]}) == {:error, :invalid_tx}
    assert Chain.add_block(c.chain, %{b2 | txs: [:foo]}) == {:error, :invalid_tx}
  end

  # test forks

  test "branche de même longueur ", c do
    b1 = Block.candidate(c.genesis, [c.tx1], 1)
    b1_bis = Block.candidate(c.genesis, [c.tx3], 1)

    {:ok, chain, _} = Chain.add_block(c.chain, b1)

    assert {:ok, chain, :side_branch} = Chain.add_block(chain, b1_bis)

    assert Chain.last(chain) == Block.block_hash(b1)
    # vérifie si le hash est dans la chaine
    assert Chain.has_hash?(chain, Block.block_hash(b1_bis))
    assert Chain.height(chain) == 1
  end

  test "fork :  on bascule dans une autre branche", c do
    b1 = Block.candidate(c.genesis, [c.tx1, c.tx2], 1)
    b1_bis = Block.candidate(c.genesis, [c.tx1], 2)
    b2 = Block.candidate(b1_bis, [c.tx3], 3)

    # g -- b1  ---> [tx1,tx2]
    # g -- b1_bis -- b2 [tx1,tx3]

    {:ok, chain, _} = Chain.add_block(c.chain, b1)
    {:ok, chain, new_branch} = Chain.add_block(chain, b1_bis)
    assert {:ok, chain, {:new_bB, rolled_back, applied}} = Chain.add_block(chain, b2)

    assert rolled_back == [c.tx1, c.tx2]
    assert applied == [c.tx1, c.tx3]

    assert Chain.last(chain) == Block.block_hash(b2)
    assert Chain.height(chain) == 2

    assert WorldState.get_balance(Chain.last_state(chain), c.p1) == 95
    assert WorldState.get_balance(Chain.last_state(chain), c.p2) == 105
  end

  test " fork - hard : on bascule dans une autre branche", c do
    b1 = Block.candidate(c.genesis, [c.tx1, c.tx2, c.tx3], 1)
    b1_bis = Block.candidate(c.genesis, [c.tx1, c.tx4], 2)
    b2 = Block.candidate(b1_bis, [c.tx5], 3)

    {:ok, chain, _} = Chain.add_block(c.chain, b1)
    {:ok, chain, :side_branch} = Chain.add_block(chain, b1_bis)
    assert {:ok, chain, {:new_bB, rolled_back, applied}} = Chain.add_block(chain, b2)
    # txs de b1, la branche abandonnée
    assert rolled_back == [c.tx1, c.tx2, c.tx3]
    # txs de b1_bis puis b2, dans l'ordre
    assert applied == [c.tx1, c.tx4, c.tx5]
    assert Chain.last(chain) == Block.block_hash(b2)
    assert Chain.height(chain) == 2
  end
end
