#!/bin/sh
SC=/private/tmp/claude-501/s/215974115691/scratchpad/rtl6
cd $SC
(TB=tb_m6lat TBF=tb_m6lat TMAX=3_000_000_000 ./runm6.sh $SC/lat -DM6_SKIPA -DM6_NC=222 -DM6_NOPS=${NOPS:-700} -DM6_TMAX=3_000_000_000 > lat74.out 2>&1 &
 cp -r lat lat54; TB=tb_m6lat TBF=tb_m6lat ./runm6.sh $SC/lat54 -DM6_SKIPA -DM6_NC=222 -DM6_NOPS=${NOPS:-700} -DM6_TMAX=3_000_000_000 -DM6_TCORE=18.5185185 -DM6_CORE_HZ=54_000_000 > lat54.out 2>&1 &
 wait)
