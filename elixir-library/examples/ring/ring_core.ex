defmodule Examples.Ring.Core do
  @moduledoc """
  The "core" half of the ring example: a `core_fun` (`DESIGN.md` §4.1)
  passed to `ElixirLibrary.ExperimentController.run/6`, ported from
  `LecturesCode/00-Template/ring_example.ex`'s `RingExample.core_loop/0`
  onto the real `ElixirLibrary` API. N peers form a ring: node-1 sends a
  token to node-2, which forwards it to node-3, ... until it reaches the
  last node, which sends it back to node-1, closing the ring. node-1
  measures and reports the round-trip time.

  This module only ever handles the protocol's own messages
  (`{:next_hop, ...}`, `{:ring, token}`) — never anything from the
  experiment controller. That's `Examples.Ring.Driver`'s job, and the
  split between the two is load-bearing, not incidental: see
  `ElixirLibrary.ExperimentController`'s moduledoc and
  `LecturesCode/00-Template/README.md`'s "Why two processes per peer, not
  one".

  Namespaced under `Examples.Ring` (rather than a bare `RingExample`, as
  in `LecturesCode`) so this worked example doesn't add a top-level name
  to the library's own namespace — it's a consumer of `ElixirLibrary`'s
  public API, not part of it (`DESIGN.md` §4 doesn't list example
  protocols).
  """

  alias ElixirLibrary.{DistributionEmulator, Peer}

  # ===== the ring's one and only protocol step =====
  #
  # A node's core needs to know its own next hop's core pid before any ring
  # traffic can arrive — its driver sends that once, as the very first
  # message this process ever receives (see Examples.Ring.Driver.driver/2),
  # which is safe: a driver always registers itself, and so is always
  # reachable, before it can send anything at all. That single setup
  # message is not part of the ring protocol itself, so it's kept as its
  # own receive, before the one that actually handles {:ring, token}.
  def core_loop do
    {next_pid, driver_pid} =
      receive do
        {:next_hop, next_pid, driver_pid} -> {next_pid, driver_pid}
      end

    # node-1 is the one that starts the dissemination, so it's also the one
    # that stamps the start time — right here, at the moment it actually
    # sends the token, in the same process that will later see the token
    # come back (core_loop/0 doesn't hand this off to its driver the way it
    # does :done below, since nothing outside this process needs it). Every
    # other node has nothing to start: it only ever waits for
    # {:ring, token} to arrive.
    start_time =
      if Peer.node_id() == 1 do
        start_time = System.monotonic_time(:millisecond)
        DistributionEmulator.send_m(next_pid, {:ring, "token"})
        start_time
      end

    # {:ring, token} is this node's one and only hop. node-1 is the
    # exception — it started the token, so seeing it again means the
    # circle is complete and it must NOT forward it again (that would spin
    # forever). Every other node just relays it onward.
    receive do
      {:ring, token} ->
        if Peer.node_id() == 1 do
          elapsed = System.monotonic_time(:millisecond) - start_time
          IO.puts("#{Peer.node_name()} closes the ring: #{inspect(token)} (#{elapsed} ms)")
        else
          IO.puts("#{Peer.node_name()} forwards #{inspect(token)}")
          DistributionEmulator.send_m(next_pid, {:ring, token})
        end
    end

    # Signal the driver that this node's part of the protocol is over,
    # whether it's node-1 or not, then stop right here — a protocol that
    # keeps running for the whole experiment would recurse (core_loop())
    # instead; this one has exactly one message to handle, ever. See
    # Examples.Ring.Driver.driver/2 for why the driver needs this signal
    # at all, instead of only waiting for {:stop, master}.
    send(driver_pid, :done)
  end
end
