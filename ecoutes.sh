# Chaque façon d'écouter : ce qu'elle reçoit, et ce qu'elle coûte.
for w in "$@"; do
  : > e.log; open -n -g -o e.log --env FACON=$w Ecoute.app; sleep 8
  sudo powermetrics --samplers tasks -i 6000 -n 1 > p.txt 2>/dev/null; sleep 4; case $w in *aller-retour*) sleep 9;; esac
  cat e.log; r=""
  for n in Ecoute coreaudiod; do l=$(grep -aE "^$n +[0-9]" p.txt | head -1 | awk '{printf "%7.1f ms/s, %5.1f réveils/s", $3, $7+0}'); [ -n "$l" ] && r="$r | $n $l"; done
  echo "MESURE $(printf '%-34s' "$w")$r"; pkill -9 -x Ecoute; sleep 1
done
true
