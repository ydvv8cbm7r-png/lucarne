# mesure.sh <nom> <Lucarne.app ou -> <VAR=valeur,VAR=valeur> [attente] : ce que coûte une situation, à l'app et à macOS.
nom=$1; app=$2; attente=${4:-16}; qui=$(basename "$app" .app)
if [ "$app" != "-" ]; then
  opts=(); IFS=, read -ra v <<< "$3"; for x in "${v[@]}"; do opts+=(--env "$x"); done
  : > app.log; open -n -g -o app.log --stderr err.log "${opts[@]}" "$app"; sleep $attente
fi
sudo powermetrics --samplers tasks -i 10000 -n 1 > p.txt 2> perr.txt
r=""
for n in Lucarne Rebord WindowServer coreaudiod Joueur; do
  l=$(grep -aE "^$n +[0-9]" p.txt | head -1 | awk '{printf "%7.1f ms/s, %5.1f réveils/s", $3, $7+0}')
  [ -n "$l" ] && r="$r | $n $l"
done
echo "MESURE $(printf '%-34s' "$nom")$r"
if [ "$app" != "-" ]; then
  [ -n "$PHOTO" ] && screencapture -x "photo-$PHOTO.png"
  if [ -n "$FOUILLE" ]; then sample $qui 4 -file s.txt > /dev/null 2>&1; echo "FOUILLE $nom"; sed -n '/Call graph/,/Total number/p' s.txt | sed -n 1,260p | cut -c1-230 | sed 's/^/F /'; sed -n '/Sort by top of stack/,/Binary Images/p' s.txt | sed -n 1,28p | sed 's/^/F /'; fi
  grep -a SONDE app.log | tail -2
  pkill -x $qui; for _ in 1 2 3 4 5 6 7 8; do pgrep -x $qui >/dev/null || break; sleep 0.5; done; pkill -9 -x $qui; sleep 1
fi
true
