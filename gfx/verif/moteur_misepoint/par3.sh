#!/bin/sh
SC=/private/tmp/claude-501/s/215974115691/scratchpad/rtl5
$SC/run1.sh $SC/m/c2 > $SC/m/c2.out 2>&1 &
$SC/run1.sh $SC/m/c3 -DM5_TCORE=18.5185185 -DM5_CORE_HZ=54_000_000 > $SC/m/c3.out 2>&1 &
$SC/run1.sh $SC/m/c4 -DM5_BURST=16 > $SC/m/c4.out 2>&1 &
wait
