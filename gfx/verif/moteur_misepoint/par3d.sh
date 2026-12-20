#!/bin/sh
SC=/private/tmp/claude-501/s/215974115691/scratchpad/rtl5
export TMAX=6_000_000
$SC/run1.sh $SC/m/c3f -DM5_TCORE=18.5185185 -DM5_CORE_HZ=54_000_000 > $SC/m/c3f.out 2>&1 &
$SC/run1.sh $SC/m/c7 -DM5_TCORE=18.5185185 -DM5_CORE_HZ=54_000_000 -DM5_BURST=24 > $SC/m/c7.out 2>&1 &
wait
