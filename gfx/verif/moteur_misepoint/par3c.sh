#!/bin/sh
SC=/private/tmp/claude-501/s/215974115691/scratchpad/rtl5
export TMAX=120_000_000
$SC/run1.sh $SC/m/c2b > $SC/m/c2b.out 2>&1 &
$SC/run1.sh $SC/m/c3b -DM5_TCORE=18.5185185 -DM5_CORE_HZ=54_000_000 -DM5_BURST=16 > $SC/m/c3b.out 2>&1 &
$SC/run1.sh $SC/m/c3c -DM5_TCORE=18.5185185 -DM5_CORE_HZ=54_000_000 > $SC/m/c3c.out 2>&1 &
wait
