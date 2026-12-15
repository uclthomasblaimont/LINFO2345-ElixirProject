defmodule Blockchain.Chain do
  alias Blockchain.WorldState
  alias Blockchain.Block
  alias Blockchain.Transaction

  defstruct chain: %{}, ht: %{}, states: %{}, bb: nil, d: nil, max_size: nil

  def new(genesis, target, size) do
    b0 = Block.genesis()
    h0 = Block.block_hash(b0)

    %__MODULE__{
      chain: %{h0 => b0},
      states: %{h0 => genesis},
      ht: %{h0 => 0},
      bb: h0,
      d: target,
      max_size: size
    }
  end

  # https://elixir.hexdocs.pm/Map.html

  def get_hash(%__MODULE__{chain: chain}, h) do
    Map.get(chain, h)
  end

  def has_hash?(%__MODULE__{chain: chain}, h) do
    Map.has_key?(chain, h)
  end

  def last(%__MODULE__{bb: bb}) do
    bb
  end

  # cherche le dernier block donc le bb
  def last_block(%__MODULE__{chain: chain, bb: bb}) do
    Map.fetch!(chain, bb)
  end

  # cherche le dernier état du block
  def last_state(%__MODULE__{states: states, bb: bb}) do
    Map.fetch!(states, bb)
  end

  # cherche la hauteur du dernier bloc
  def height(%__MODULE__{ht: ht, bb: bb}), do: Map.fetch!(ht, bb)

  defp has_parent?(%__MODULE__{} = chain, %Block{} = block) do
    if has_hash?(chain, block.parent), do: :ok, else: {:error, :unknown_parent}
  end

  defp check_height(%__MODULE__{} = chain, %Block{} = block) do
    if block.height == chain.ht[block.parent] + 1, do: :ok, else: {:error, :wrong_height}
  end

  defp check_pow?(%__MODULE__{} = chain, %Block{} = block) do
    if Block.pow_ok?(block, chain.d), do: :ok, else: {:error, :invalid_pow}
  end

  @doc """
  function valid(B, C, d, max_size) % B delivered, B
  ∉ C
  P := B.prev % block linked by B
  if P ∉ C then return false % link: no orphan
  if B.height ≠ ht[P] + 1 then return false % height
  if hash(B.header) ≥ d then return false % nonce solves PoW
  if B.root ≠ root(B.txs) then return false % header covers txs
  if size(B) > max_size then return false % block size
  σ := replay(state(P), B.txs) % replay all transactions
  if σ = ⊥ ∨ root(σ) ≠ B.sroot then return false % state root
  return true
  """

  # changer la difficulté , vérifier la fonction pow_ok pour voir si  c est ok car il n'y a pas de difficulté en place

  def valid(%__MODULE__{} = tree, %Block{} = block) do
    with :ok <- Block.check_format(block, tree.max_size), # vérification du format des transactions si c est pas bon on ne continue pas
         :ok <- has_parent?(tree, block),
         :ok <- check_height(tree, block),
         :ok <- check_pow?(tree, block) do
      WorldState.apply_txs(Map.fetch!(tree.states, block.parent), block.txs)
      # pas de else car l'erreur sera remonter normalement

    end
  end

  # function adopt(B)
  #   A := ancestor(bB, B)
  #   X := bB ; while X ≠ A do M := M ∪ X.txs ; X := X.prev od    % roll back
  #   X := B  ; while X ≠ A do M := M \ X.txs ; X := X.prev od    % replay
  #   bB := B

  def adopt(%__MODULE__{} = tree, hash) do
    ancestor = ancestor(tree, tree.bb, hash) # on va chercher l'ancêtre commun
    rolled_back = tree |> blocks_until(tree.bb, ancestor) |> Enum.flat_map(fn b -> b.txs end) # on récupère les transactions annulés à cause du changement de branche

    applied =
      tree |> blocks_until(hash, ancestor) |> Enum.reverse() |> Enum.flat_map(fn b -> b.txs end) # on récupère les transactions appliqués dans la nouvelles branches

    {rolled_back, applied, %{tree | bb: hash}}
  end

  def ancestor(%__MODULE__{} = chain, x, y) do
    cond do
      # ou x
      x == y -> y
      # x sera le bloc pref
      chain.ht[x] >= chain.ht[y] -> ancestor(chain, chain.chain[x].parent, y)
      # y sera le bloc pref
      true -> ancestor(chain, x, chain.chain[y].parent)
    end
  end

  def add_block(%__MODULE__{} = tree, %Block{} = block) do
    cond do
      # on check si toutes les transactions sont bien formées

      not is_list(block.txs) or
          not Enum.all?(block.txs, fn tx -> Transaction.check_format(tx) == :ok end) ->
        {:error, :invalid_tx}

      # check si le block est déjà présent
      has_hash?(tree, Block.block_hash(block)) ->
        {:error, :block_already_present}

      # on va rajouter le block si le block même est valide
      true ->
        with {:ok, sigma} <- valid(tree, block) do
          hash = Block.block_hash(block)

          tree = %{
            tree
            | chain: Map.put(tree.chain, hash, block),
              ht: Map.put(tree.ht, hash, Map.fetch!(tree.ht, block.parent) + 1),
              states: Map.put(tree.states, hash, sigma)
          }

          # branch continues
          if Map.fetch!(tree.ht, hash) > height(tree) do
            {rolled_back, applied, tree} = adopt(tree, hash)
            # fork solved
            {:ok, tree, {:new_bB, rolled_back, applied}}
          else
            {:ok, tree, :side_branch}
          end
        end
    end
  end

  def add_block(%__MODULE__{}, _no_block) do
    {:error, :not_a_block}
  end

  # Blocs de `h` jusqu'à `a` (a exclu), tip en premier : le « while X ≠ A » des slides.
  defp blocks_until(_c, a, a), do: []

  # voyage à travers les blocs pour trouver le bloc parent commun
  defp blocks_until(c, h, a) do
    b = Map.fetch!(c.chain, h)
    [b | blocks_until(c, b.parent, a)]
  end

  # Rtn lst des blocs de la main chain, du dernier bloc au bloc genesis
  def main_blocks(tree) do
    genesis_hash = Block.block_hash(Block.genesis())

    blocks_until(tree, tree.bb, genesis_hash)
    |> Enum.reverse()
  end
end
