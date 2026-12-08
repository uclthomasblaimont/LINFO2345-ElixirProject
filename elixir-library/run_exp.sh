#!/bin/bash

set -e

cd "$(dirname "$0")"

case "${1:-}" in exp1|exp2|exp3|exp4|exp5)
    mix run examples/blockchain/experiments.exs "$1"
    ;;
  *)
    echo "Usage: $0 exp1|exp2|exp3|exp4|exp5"
    exit 1
    ;;
esac