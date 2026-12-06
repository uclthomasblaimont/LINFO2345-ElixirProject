#!/bin/bash

for i in {1..5}; do
  echo -e "\e[32m runs with $i seed(s) \e[0m"
  mix run -e "Blockchain.Master.start(5 , [seed: $i , space_size: 10], %{running_time: 3000, difficulty: 10})"
done