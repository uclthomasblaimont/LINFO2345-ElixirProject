defmodule Blockchain.Blockchain do


  alias Blockchain.WorldState
  alias Blockchain.Block


  defstruct chain: %{},ht: %{}, states: %{}, bb: nil, d: nil, max_size: nil

  def new(genesis,target,size) do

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


  #https://elixir.hexdocs.pm/Map.html

  def get_hash(%__MODULE__{chain: chain}, h) do
    Map.get(chain,h)
  end

  def has_hash?(%__MODULE__{chain: chain},h) do
    Map.has_key?(chain,h)
  end

  def last(%__MODULE__{bb: bb}) do bb end

  #cherche la valeur associé au bloc bb
  def last_block(%__MODULE__{chain: chain ,bb: bb}) do Map.fetch(chain,bb) end

  # cherche le world state du dernier bloc
  def last_state(%__MODULE__{states: states , bb: bb}) do Map.fetch(states,bb) end

  # cherche la hauteur du dernier bloc
  def last_height(%__MODULE__{chain: chain , bb: bb}) do Map.fetch(chain,bb).height end

  def height(%__MODULE__{ht: ht, bb: bb}), do: Map.fetch!(ht, bb)

  def has_parent?(%__MODULE__{} = chain , %Block{} = block) do
     if has_hash?(chain,block.parent), do:  :ok , else: {:error, :unknow_parent}
  end

  def check_height(%__MODULE__{} = chain , %Block{} = block) do

    if block.height == chain.ht[block.parent] + +1 , do: :ok , else: {:error , :wrong_height}

  end

  def check_pow(%__MODULE__{} = chain , %Block{} = block) do
    if Block.pow_ok?(block,chain.d), do: :ok , else: {:error , :invalid_pow}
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

  def valid(%__MODULE__{} = tree ,  %Block{} = block  , difficulty , max_size) do
    with :ok  <- Block.check_format(block,tree.max_size),
         :ok  <- has_parent?(tree,block),
         :ok  <- check_height(tree,block),
         :ok  <- check_pow(tree,block) do
           WorldState.apply_txs(Map.fetch(tree.states,block.parent), block.txs)
         end




  end


  def adopt() do

  end


  def ancestor() do

  end


  def add_block(%__MODULE__{} = tree , %Block{} = b) do


    cond do


      has_hash?(tree,Block.block_hash(b)) -> {:error , :block_already_present}




    end

    # vérifier si bien formé

    # vérifier si block déjà présent dans la chain

  end

  def add_block(%__MODULE__{}, _no_block) do
    {:error , :not_a_block}
  end





end
