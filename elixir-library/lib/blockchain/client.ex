defmodule Blockchain.Client do
  # Generates signed transactions + submits them to the local blockchain core

  alias Blockchain.Transaction

  # Start a client during the experiment's work phase (bidirectional communication with the core)
  def start_link(core, {public_key, private_key}, addresses, opts \\ []) do
    interval = Keyword.get(opts, :interval, 200)
    amount = Keyword.get(opts, :amount, 1)

    # Ici on va check que les args sont valides pr éviter une espérience avec des paramètres incohérents
    unless is_integer(interval) and interval > 0 do
      raise ArgumentError, "interval must be a positive integer >_<"
    end

    unless is_integer(amount) and amount > 0 do
      raise ArgumentError, "amount must be a positive integer >_<"
    end

    my_address = Transaction.address(public_key)

    recipients = addresses |> Enum.uniq() |> Enum.reject(fn address -> address == my_address end)

    state = %{
      # pid du core
      core: core,
      public_key: public_key,
      private_key: private_key,
      recipients: recipients,
      interval: interval,
      amount: amount,
      nonce: 1
    }

    # Crée un processus et établit un lien avec le Driver
    spawn_link(fn ->
      core_ref = Process.monitor(core)
      loop(state, core_ref)
    end)
  end

  # Stop the client and wait for its termination
  def stop(client) do
    # Processus informé qd autre processus (ici client) se termine
    ref = Process.monitor(client)
    send(client, :stop)

    receive do
      {:DOWN, ^ref, :process, ^client, _reason} ->
        :ok
    end
  end

  # Generate transactions periodically until stopped
  defp loop(state, core_ref) do
    receive do
      :stop ->
        :ok

      {:DOWN, ^core_ref, :process, _pid, _reason} ->
        :ok
    after
      # si pas de msg stop reçu on continue à générer des transactions
      state.interval ->
        new_state = submit_transaction(state)
        loop(new_state, core_ref)
    end
  end

  # No transaction can be generated without a recipient
  defp submit_transaction(%{recipients: []} = state) do
    state
  end

  defp submit_transaction(state) do
    recipient = Enum.random(state.recipients)

    tx =
      Transaction.new(
        state.public_key,
        state.private_key,
        recipient,
        state.amount,
        state.nonce
      )

    send(state.core, {:submit_transaction, tx})

    %{state | nonce: state.nonce + 1}
  end
end
