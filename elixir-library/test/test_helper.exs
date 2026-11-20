# Tests tagged :timing depend on a real crash_start..crash_end window (a
# deadline, not a timer -- DESIGN.md §10) racing against live scheduling,
# so they assert bounds/contracts rather than exact values. They're
# excluded by default to keep `mix test` fast and deterministic; run them
# explicitly with `mix test --include timing` (or `--only timing` to run
# just that subset).
ExUnit.start(exclude: [:timing])
