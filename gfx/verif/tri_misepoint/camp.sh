#!/bin/sh
# usage: camp.sh tag seed0 nseeds ntri [gen args]  -> exécute 3 à la fois
SC=/private/tmp/claude-501/s/215974115691/scratchpad/rtl6
export PATH=/private/tmp/claude-501/s/215974115691/scratchpad/venv/bin:$PATH
TAG=$1; S0=$2; NS=$3; NT=$4; shift 4
one() {
  s=$1; shift
  d=$SC/c_${TAG}_$s
  python3 $SC/gen6.py $d $s $NT "$@" > $d.gen 2>&1
  TAILN=40 $SC/run6.sh $d 2>&1 | grep -E "^(OK|ECHEC)|mem\[|PIX|REJ|faux" | head -4 | sed "s/^/seed $s: /"
}
i=0
while [ $i -lt $NS ]; do
  s=$((S0+i))
  one $s "$@" &
  if [ $((i%${PAR:-3})) -eq $((${PAR:-3}-1)) ]; then wait; fi
  i=$((i+1))
done
wait
