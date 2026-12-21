#!/bin/zsh
cd "$(dirname "$0")"
tv=0; tt=0; tev=0; fail=0
while read a; do
  out=$(./run.sh ${=a} 2>&1)
  nvt=$(echo "$out" | grep '^NVT' ); res=$(echo "$out" | tail -1)
  echo "$a : $res"
  case "$res" in OK*) ;; *) fail=1;; esac
done <<'LIST'
cube 1 0 1 0 100
cube 2 0 0 30 20
scene 101 50 1 0 100
scene 102 50 0 25 55
scene 103 40 1 40 30
dirige 104 60 1 0 100
dirige 105 60 0 15 70
dirige 106 40 1 50 25
hors 107 40 1 0 100
hors 108 40 0 20 50
inval 109 3 1 0 100
inval 110 3 0 30 40
abort 111 120 0 0 100
abort 112 120 0 25 50
LIST
echo fail=$fail
