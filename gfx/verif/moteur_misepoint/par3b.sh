#!/bin/sh
SC=/private/tmp/claude-501/s/215974115691/scratchpad/rtl5
$SC/run1.sh $SC/m/c5 -DM5_SEG=14 -DM5_BURST=3 > $SC/m/c5.out 2>&1 &
$SC/run1.sh $SC/m/c6 -DM5_SEG=33 -DM5_BURST=128 -DM5_TCORE=18.5185185 -DM5_CORE_HZ=54_000_000 > $SC/m/c6.out 2>&1 &
wait
