defmodule Blockchain.ChainTest do
  use ExUnit.Case, async: true

  alias ElixirLibrary.Crypto
  alias Blockchain.{Block, Chain, Transaction, WorldState}

  # Deux comptes (alice, bob) avec 100 jetons chacun.
  # d = Block.target(0) : tout bloc passe le PoW, inutile de miner dans les tests.
  setup do
    {a_pub, a_priv} = Crypto.generate_keypair()
    {b_pub, b_priv} = Crypto.generate_keypair()
    alice = Transaction.address(a_pub)
    bob = Transaction.address(b_pub)

    state0 = WorldState.new([alice, bob], 100)
    chain = Chain.new(state0, Block.target(0), 10)

    tx1 = Transaction.new(a_pub, a_priv, bob, 10, 1)
    tx2 = Transaction.new(a_pub, a_priv, bob, 20, 2)
    tx3 = Transaction.new(b_pub, b_priv, alice, 5, 1)

    %{
      chain: chain,
      state0: state0,
      g: Block.genesis(),
      tx1: tx1,
      tx2: tx2,
      tx3: tx3,
      alice: alice,
      bob: bob
    }
  end

  # ---------- new et lecture ----------

  test "new : seulement le genesis, à la hauteur 0", %{chain: chain, g: g, state0: state0} do
    h0 = Block.block_hash(g)
    assert Chain.height(chain) == 0
    assert Chain.last(chain) == h0
    assert Chain.last_block(chain) == g
    assert Chain.last_state(chain) == state0
    assert Chain.has_hash?(chain, h0)
    assert Chain.get_hash(chain, h0) == g
  end

  test "get_hash renvoie nil pour un bloc inconnu", %{chain: chain} do
    refute Chain.has_hash?(chain, <<1::256>>)
    assert Chain.get_hash(chain, <<1::256>>) == nil
  end

  # ---------- valid ----------

  test "valid renvoie le world state après le bloc", c do
    b1 = Block.candidate(c.g, [c.tx1], 1)
    assert {:ok, sigma} = Chain.valid(c.chain, b1)
    assert WorldState.get_balance(sigma, c.alice) == 90
    assert WorldState.get_balance(sigma, c.bob) == 110
  end

  # ---------- add_block : cas simples ----------

  test "un bloc qui prolonge la tip devient la nouvelle tip", c do
    b1 = Block.candidate(c.g, [c.tx1], 1)

    assert {:ok, chain, {:new_bB, [], [tx]}} = Chain.add_block(c.chain, b1)
    assert tx == c.tx1
    assert Chain.height(chain) == 1
    assert Chain.last(chain) == Block.block_hash(b1)
    assert WorldState.get_balance(Chain.last_state(chain), c.alice) == 90
    assert WorldState.get_balance(Chain.last_state(chain), c.bob) == 110
  end

  test "deux blocs à la suite", c do
    b1 = Block.candidate(c.g, [c.tx1], 1)
    b2 = Block.candidate(b1, [c.tx2], 1)

    {:ok, chain, _} = Chain.add_block(c.chain, b1)
    assert {:ok, chain, {:new_bB, [], [_]}} = Chain.add_block(chain, b2)
    assert Chain.height(chain) == 2
    assert WorldState.get_balance(Chain.last_state(chain), c.alice) == 70
  end

  # ---------- add_block : erreurs ----------

  test "un bloc déjà présent est refusé", c do
    b1 = Block.candidate(c.g, [c.tx1], 1)
    {:ok, chain, _} = Chain.add_block(c.chain, b1)
    assert Chain.add_block(chain, b1) == {:error, :block_already_present}
  end

  test "un bloc dont le parent est inconnu est refusé", c do
    b1 = Block.candidate(c.g, [c.tx1], 1)
    b2 = Block.candidate(b1, [], 1)
    # b1 n'a jamais été ajouté
    assert Chain.add_block(c.chain, b2) == {:error, :unknown_parent}
  end

  test "une mauvaise hauteur est refusée", c do
    b1 = Block.candidate(c.g, [], 1)
    assert Chain.add_block(c.chain, %{b1 | height: 5}) == {:error, :wrong_height}
  end

  test "un bloc qui ne passe pas le PoW est refusé", c do
    # cible 0 : aucun hash n'est strictement inférieur à 0
    hard = Chain.new(c.state0, 0, 10)
    b1 = Block.candidate(c.g, [], 1)
    assert Chain.add_block(hard, b1) == {:error, :invalid_pow}
  end

  test "un bloc avec trop de transactions est refusé", c do
    small = Chain.new(c.state0, Block.target(0), 1)
    b1 = Block.candidate(c.g, [c.tx1, c.tx3], 1)
    assert Chain.add_block(small, b1) == {:error, :too_many_txs}
  end

  test "un bloc avec une transaction sans fonds est refusé", c do
    {p_pub, p_priv} = Crypto.generate_keypair()
    poor = Transaction.new(p_pub, p_priv, c.bob, 1, 1)
    b1 = Block.candidate(c.g, [poor], 1)
    assert Chain.add_block(c.chain, b1) == {:error, :insufficient_balance}
  end

  test "un bloc avec une transaction falsifiée est refusé", c do
    bad = %{c.tx1 | amount: 999}
    b1 = Block.candidate(c.g, [bad], 1)
    assert {:error, _} = Chain.add_block(c.chain, b1)
  end

  test "des données corrompues sont refusées sans crash", c do
    assert Chain.add_block(c.chain, :foo) == {:error, :not_a_block}

    b1 = Block.candidate(c.g, [], 1)
    assert Chain.add_block(c.chain, %{b1 | txs: [:foo]}) == {:error, :invalid_tx}
  end

  # ---------- Forks ----------

  test "égalité : on garde la branche reçue en premier", c do
    b1 = Block.candidate(c.g, [c.tx1], 1)
    b1_bis = Block.candidate(c.g, [c.tx3], 2)

    {:ok, chain, _} = Chain.add_block(c.chain, b1)
    assert {:ok, chain, :side_branch} = Chain.add_block(chain, b1_bis)

    # la tip ne bouge pas, mais b1_bis est gardé dans la chaîne
    assert Chain.last(chain) == Block.block_hash(b1)
    assert Chain.has_hash?(chain, Block.block_hash(b1_bis))
    assert Chain.height(chain) == 1
  end

  test "fork : on bascule sur la branche strictement plus longue (slide 20)", c do
    #           ┌─ b1     [tx1, tx2]     reçu en premier, abandonné ensuite
    # genesis ──┤
    #           └─ b1_bis [tx1] ── b2 [tx3]
    b1 = Block.candidate(c.g, [c.tx1, c.tx2], 1)
    b1_bis = Block.candidate(c.g, [c.tx1], 2)
    b2 = Block.candidate(b1_bis, [c.tx3], 3)

    {:ok, chain, _} = Chain.add_block(c.chain, b1)
    {:ok, chain, :side_branch} = Chain.add_block(chain, b1_bis)
    assert {:ok, chain, {:new_bB, rolled_back, applied}} = Chain.add_block(chain, b2)

    # txs de b1 à remettre dans le mempool, txs de b1_bis et b2 à en retirer :
    # le core finira avec M = {tx2} (tx1 est dans les deux branches)
    assert rolled_back == [c.tx1, c.tx2]
    assert applied == [c.tx1, c.tx3]

    assert Chain.last(chain) == Block.block_hash(b2)
    assert Chain.height(chain) == 2

    # le world state suit la nouvelle chaîne : alice -10 +5, bob +10 -5
    assert WorldState.get_balance(Chain.last_state(chain), c.alice) == 95
    assert WorldState.get_balance(Chain.last_state(chain), c.bob) == 105
  end

  test "un bloc d'une branche secondaire est validé sur l'état de son parent", c do
    # tx1 est dans b1 (chaîne principale) mais pas dans b1_bis :
    # b2 construit sur b1_bis peut donc contenir tx1
    b1 = Block.candidate(c.g, [c.tx1], 1)
    b1_bis = Block.candidate(c.g, [], 2)
    b2 = Block.candidate(b1_bis, [c.tx1], 3)

    {:ok, chain, _} = Chain.add_block(c.chain, b1)
    {:ok, chain, :side_branch} = Chain.add_block(chain, b1_bis)
    assert {:ok, _chain, {:new_bB, [_], [_]}} = Chain.add_block(chain, b2)
  end

  # ---------- ancestor ----------

  test "ancêtre commun de deux branches", c do
    b1 = Block.candidate(c.g, [], 1)
    b1_bis = Block.candidate(c.g, [], 2)
    b2 = Block.candidate(b1, [], 1)

    {:ok, chain, _} = Chain.add_block(c.chain, b1)
    {:ok, chain, _} = Chain.add_block(chain, b1_bis)
    {:ok, chain, _} = Chain.add_block(chain, b2)

    h = &Block.block_hash/1
    assert Chain.ancestor(chain, h.(b2), h.(b1_bis)) == h.(c.g)
    assert Chain.ancestor(chain, h.(b2), h.(b1)) == h.(b1)
    assert Chain.ancestor(chain, h.(b1), h.(b1)) == h.(b1)
  end
end
