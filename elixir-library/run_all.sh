#!/bin/bash

set -e

cd "$(dirname "$0")"

for exp in exp1 exp2 exp3 exp4 exp5; do
    echo "Running $exp..."
    bash run_exp.sh "$exp"
done

echo "All experiments completed."