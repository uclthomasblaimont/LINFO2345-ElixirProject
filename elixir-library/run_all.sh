#!/bin/bash

set -e


SEEDS="1 2 3"
TIME=10000


run() {  # run <experiment> <extra options...>
  local exp=$1; shift
  local name; name=$(echo "$*" | tr -d ' -')
  echo "[$exp] $*"
  mix run scripts/run_experiment.exs --out "results/$exp.csv" \
    --log "logs/$exp/$name.log" --time "$TIME" "$@" | grep "^CSV:"
}


#The time for transactions to be included in a block, and the throughput (transactions per second), 
#as a function of N , the block size B and the difficulty d;


exp1(){

    for i in $SEEDS; do
        for cfg in "5 10 8" "10 10 8" "20 10 8" "5 2 8" "5 50 8" "5 10 6" "5 10 10"; do
            set -- $cfg
            run exp1_inclusion --seed "$seed" --nodes "$1" --max-size "$2" --difficulty "$3"
        done
    done

}


#The fork rate (abandoned blocks over all mined blocks) as a function of the difficulty and of the network latency (:space_size)

exp2(){


    for i in $SEEDS; do 
        for d in 6 8 10; do
            for space in 10 100 500 1000; do
                run exp2_forks --seed "$seed" --difficulty "$d" --space "$space"
            done
        done
    done 
}


#The dissemination of gossip: the fraction of nodes that receive a transaction, and how long it takes, as a function of the fanout k and of the loss rate;

exp3(){

    for i in $SEEDS; do 
        for k in 1 2 3 4; do 
            for loss in 0 10 20 30 50; do 
                run exp3_gossip --seed "$seed" --fanout "$k" --loss "$loss"
            done
        done
    done

}

#The behaviour of the system with crashed nodes and with message loss.

exp4(){

    for i in $SEEDS; do
        for crashes in 0 1 2; do
            for loss in 0 20 40; do
                run exp4_faults --seed "$seed" --crashes "$crashes" --crash-start 2000 --crash-end 6000 --loss "$loss"
            done
        done
    done

}


case "${1:-}" in
  exp1|exp2|exp3|exp4) "$1" ;;
  all) exp1; exp2; exp3; exp4 ;;
  *) echo "usage: $0 exp1|exp2|exp3|exp4|all"; exit 1 ;;
esac