# The ring example, on the real ElixirLibrary API — run with:
#
#   mix run examples/ring/run.exs
#
# from the repo root. `mix run` compiles lib/ (so ElixirLibrary.* is
# available) before executing this script, but examples/ isn't part of the
# compiled library (DESIGN.md §4 — example protocols aren't public API), so
# the core/driver/master modules are loaded explicitly here instead of via
# `alias`/`import` the way a compiled module would.
Code.require_file("ring_core.ex", __DIR__)
Code.require_file("ring_driver.ex", __DIR__)

# A fixed seed makes the coordinates (and hence latencies, and any loss
# rolls) reproducible across runs, so a first-time reader gets the same
# output shown below instead of having to guess whether a change they made
# is what changed the numbers. Edit `number_of_nodes` and `opts` below to
# experiment the way LecturesCode/00-Template/README.md's "Part 3 —
# Examples of use" does with its --space-size/--crashes/--loss-rate flags —
# this script is deliberately simpler than that bash harness (building one
# is out of scope here): one `opts` keyword list to edit and rerun.
number_of_nodes = 5

params = %{difficulty_bits: 8}

opts = [
  seed: 1,
  # Uncomment exactly one of the lines below at a time (rerun after each)
  # to see Part 3's effects for yourself — "node-1 closes the ring: ..."
  # is the line to watch for; its absence is exactly as informative as
  # its presence. Leaving space_size out entirely uses run/6's default
  # (100), matched above.
  #
  # Bigger space_size => bigger per-hop latency => bigger round-trip time,
  # and past a point the ring doesn't close within running_time (2s) at
  # all — this mirrors LecturesCode/00-Template/README.md's own
  # --space-size 1000 example:
  # space_size: 1000,
  #
  # A random crash partway through the run breaks the ring permanently
  # (no retry in this protocol — see Examples.Ring.Core's moduledoc):
  # crash_count: 1, crash_start: 0, crash_end: 20,
  #
  # Message loss can drop any single hop and break the ring just as
  # surely — even a moderate rate makes a full circuit noticeably
  # unreliable, since every one of the N hops is independently at risk:
  # loss_rate: 30,
]

Blockchain.Master.start(number_of_nodes, opts, params)
