#!/bin/sh
SC=/private/tmp/claude-501/s/215974115691/scratchpad/rtl5
export TMAX=30_000_000
$SC/run1.sh $SC/m/c8 > $SC/m/c8.out 2>&1 &
$SC/run1.sh $SC/m/c9 -DM5_BURST=5 > $SC/m/c9.out 2>&1 &
wait
