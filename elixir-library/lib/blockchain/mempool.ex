defmodule Blockchain.Mempool do
  @moduledoc """
  Stores pending transactions that are not yet included
  in the main chain.
  """

  alias Blockchain.Transaction
  alias Blockchain.WorldState

  # Initialize empty mempool
  def new do
    %{}
  end

  # Get nbr of transactions
  def size(pool) do
    map_size(pool)
  end

  # Transaction already in ?
  def contains?(pool, hash) do
    Map.has_key?(pool, hash)
  end

  # Get a transaction by its hash
  def get(pool, hash) do
    Map.get(pool, hash)
  end

  # Add a transaction only if : valid AND not already present
  def add(pool, state, tx) do
    # if tx is valid against the current state AND not already present in the pool -> add it
    with :ok <- WorldState.validate_pending(state, tx) do
      hash = Transaction.hash(tx)

      if contains?(pool, hash) do
        {:error, :duplicate_transaction}
      else
        {:ok, Map.put(pool, hash, tx)}
      end
    end
  end

  # Remove a transaction by its hash
  def remove(pool, hash) do
    Map.delete(pool, hash)
  end

  # Remove transactions included in the main chain.
  def remove_txs(pool, transactions) do
    # for tx in transactions: pool := pool \ {tx} ; return pool
    Enum.reduce(transactions, pool, fn tx, acc ->
      remove(acc, Transaction.hash(tx))
    end)
  end

  # Select transactions that can be applied together (Slide 21)
  def select(pool, state, max_size)
      when is_integer(max_size) and max_size >= 0 do
    transactions =
      pool
      # Sort transactions for deter selection -> priority to lower nonce for each seneder
      |> Enum.sort_by(fn {hash, tx} ->
        {tx.from, tx.nonce, hash}
      end)
      |> Enum.map(fn {_hash, tx} -> tx end)

    select_txs(transactions, state, max_size, [])
  end

  # Cas d'arret 1 : le bloc est plein
  defp select_txs(_transactions, _state, 0, selected) do
    Enum.reverse(selected)
  end

  # Cas d'arret 2 : plus de transactions
  defp select_txs([], _state, _remaining, selected) do
    # on reverse car on a accumulé les new trans au début de la lst
    Enum.reverse(selected)
  end

  # Cas général : on analyse la transaction courante + continue with rest
  defp select_txs([tx | rest], state, remaining, selected) do
    case WorldState.apply_tx(state, tx) do
      {:ok, new_state} ->
        # [tx | selected] donc tx au début car O(1) vs O(n) si on fait selected ++ [tx]
        select_txs(rest, new_state, remaining - 1, [tx | selected])

      {:error, _reason} ->
        select_txs(rest, state, remaining, selected)
    end
  end

  # Clean Mempool: rmv transactions that are no longer valid
  def revalidate(pool, state) do
    Enum.reduce(pool, new(), fn {hash, tx}, acc ->
      # si une tx arrive en avanvce, elle n'est pas supprimée mais elle ne sera pas sélectionnée pour le bloc
      case WorldState.validate_pending(state, tx) do
        :ok ->
          Map.put(acc, hash, tx)

        {:error, _reason} ->
          acc
      end
    end)
  end

  # Reconcilier le Mempool après un fork (slide 20 blockcgain normalement)
  # Restore valid abandoned transactions and remove confirmed ones.
  def reconcile(pool, state, abandoned_txs, confirmed_txs) do
    # on retire les tx confirmées
    pool = remove_txs(pool, confirmed_txs)
    # on revalide les tx abandonnées restantes
    pool = revalidate(pool, state)

    # Ajouter ces tx abandonnées SI valides
    Enum.reduce(abandoned_txs, pool, fn tx, acc ->
      case add(acc, state, tx) do
        {:ok, new_pool} ->
          new_pool

        {:error, _reason} ->
          acc
      end
    end)
    # Sécu : Mempool INTERSECT Transactions(MainChain) = empty set
    |> remove_txs(confirmed_txs)
  end
end
