defmodule Blockchain.WorldState do
  # Represents the current state of ALL accounts. Trans are applied using pure and deterministic fcts.

  alias Blockchain.Transaction

  # Initialize the world state from the genesis accounts (100 by default)
  def new(addresses, initial_balance \\ 100) do
    Map.new(addresses, fn address ->
      # map with ini balance + nonce 0
      {address, %{balance: initial_balance, nonce: 0}}
    end)
  end

  # Getters account (balance and nonce)
  def get_account(state, address) do
    # If account doesn't exist -> rtn default account with balance 0 & nonce 0
    Map.get(state, address, %{balance: 0, nonce: 0})
  end

  # Getters balance
  def get_balance(state, address) do
    get_account(state, address).balance
  end

  # Getters nonce
  def get_nonce(state, address) do
    get_account(state, address).nonce
  end

  # Check a transaction against the current state (without modifying it)
  def validate_pending(state, tx) do
    with :ok <- Transaction.check_format(tx) do
      # Get the sender
      sender_address = Transaction.address(tx.from)
      sender = get_account(state, sender_address)

      cond do
        # if signature not valid -> rtn error
        not Transaction.valid_signature?(tx) ->
          {:error, :invalid_signature}

        # if sender doesn't have enough balance -> rtn error
        sender.balance < tx.amount ->
          {:error, :insufficient_balance}

        # if sender nonce is not valid -> rtn error BECAUSE nonce MUST BE strictly increasing
        tx.nonce <= sender.nonce ->
          {:error, :invalid_nonce}

        # if all checks passed -> rtn ok
        true ->
          :ok
      end
    end
  end

  # A transaction can only be applied in FIFO order
  def validate_tx(state, tx) do
    with :ok <- validate_pending(state, tx) do
      sender_address = Transaction.address(tx.from)
      last_nonce = get_nonce(state, sender_address)

      if tx.nonce == last_nonce + 1 do
        :ok
      else
        {:error, :invalid_nonce}
      end
    end
  end

  # Apply a valid transaction WITHOUT modifying the original state
  def apply_tx(state, tx) do
    with :ok <- validate_tx(state, tx) do
      # Get the sender
      sender_address = Transaction.address(tx.from)
      sender = get_account(state, sender_address)

      # Update sender acc with new balance and nonce
      updated_sender = %{
        balance: sender.balance - tx.amount,
        nonce: tx.nonce
      }

      state = Map.put(state, sender_address, updated_sender)

      receiver = get_account(state, tx.to)

      # Update receiver acc with new balance
      updated_receiver = %{
        receiver
        | balance: receiver.balance + tx.amount
      }

      # Update the state with the new receiver account
      state = Map.put(state, tx.to, updated_receiver)

      {:ok, state}
    end
  end

  # Replay (Slide 21 Blockchain) an ordered lst of transactions
  def apply_txs(state, []) do
    {:ok, state}
  end

  def apply_txs(state, [tx | rest]) do
    with {:ok, new_state} <- apply_tx(state, tx) do
      apply_txs(new_state, rest)
    end
  end
end
