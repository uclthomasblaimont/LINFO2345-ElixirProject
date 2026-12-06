defmodule Blockchain.Mining do
  # Local, interruptible mining process (cf slide 18)
  alias Blockchain.Block

  # core = pid du core local, candiate = block quon essaie de miner, target = cible du PoW, delay = cout simulé d'une tentative en ms
  def start(core, candidate, target, delay)
      when is_integer(delay) and delay > 0 do
    # make_ref() permet de générer un identifiant unique pour chaque tentative de minage
    ref = make_ref()

    # spawn un processus indépendant et surveille le core (avec monitor)
    pid =
      spawn(fn ->
        core_ref = Process.monitor(core)
        mine(core, core_ref, ref, candidate, target, delay)
      end)

    {pid, ref}
  end

  # Stop the current mining attempt
  def stop({pid, _ref}) do
    send(pid, :stop)
    :ok
  end

  # Mining loop: check if the candidate is valid, otherwise increment the nonce and try again
  defp mine(core, core_ref, ref, candidate, target, delay) do
    # simule cout du hashing
    receive do
      :stop -> :ok
      {:DOWN, ^core_ref, :process, _pid, _reason} -> :ok
    after
      delay ->
        # si block satisfait PoW, on transmet le block au core
        if Block.pow_ok?(candidate, target) do
          send(core, {:mined_block, ref, candidate})

          # sinon on incrémente le nonce et on relance le minage
        else
          candidate = Block.with_nonce(candidate, candidate.nonce + 1)

          mine(core, core_ref, ref, candidate, target, delay)
        end
    end
  end
end
