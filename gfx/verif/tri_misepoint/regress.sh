#!/bin/sh
SC=/private/tmp/claude-501/s/215974115691/scratchpad/rtl6
cd $SC
{
./camp.sh a 10 6 150
./camp.sh b 20 6 120 w=300 h=20 zbase=0x2000 zn=0x4000
./camp.sh d 40 3 200 w=17 h=9 base=0x1ff0 zbase=0x3000 zn=0x4000
./camp.sh e 50 6 200 ext=0.3
for d in w0 w1 wg0 wg1 mesh_1_4 mesh_1_6 mesh_2_4 mesh_3_6; do ./perfrun.sh $d; done
} 2>&1 | grep -v histo | grep -v WARN | sed 's/histogramme.*OK tri/OK tri/' | sort | uniq -c | sort -rn | head -50
