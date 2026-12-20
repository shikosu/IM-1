#!/bin/sh
SC=/private/tmp/claude-501/s/215974115691/scratchpad/rtl6
for d in "$@"; do
  ( $SC/run6.sh $SC/$d 2>&1 | grep -E "histogramme|OK tri|ECHEC" | tr '\n' ' ' | sed "s/^/$d: /" ; echo ) &
  n=$((n+1)); if [ $((n%${PAR:-3})) -eq 0 ]; then wait; fi
done
wait
