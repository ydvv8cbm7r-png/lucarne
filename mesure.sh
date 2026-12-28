# mesure.sh <nom> <app ou -> <variable=situation> [attente] : ce que coûte une situation, à l'app et à macOS.
nom=$1; app=$2; env=$3; attente=${4:-16}
pid=""
if [ "$app" != "-" ]; then env "$env" "$app" > app.log 2>&1 & pid=$!; sleep $attente; fi
sudo powermetrics --samplers tasks -i 10000 -n 1 > p.txt 2> perr.txt
for n in Lucarne Rebord WindowServer coreaudiod; do
  l=$(grep -aE "^$n +[0-9]" p.txt | head -1 | awk '{printf "%7.1f ms/s, %5.1f réveils/s", $3, $7+0}')
  [ -n "$l" ] && r="$r | $n $l"
done
echo "MESURE $(printf '%-34s' "$nom")$r"
[ -n "$pid" ] && { [ -n "$PHOTO" ] && screencapture -x "photo-$PHOTO.png"; grep -a SONDE app.log | tail -1; kill $pid; wait $pid 2>/dev/null; sleep 1; }
true
