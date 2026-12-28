# mesure.sh <nom> <app ou -> <variable=situation> : ce que coûte une situation, à l'app et à macOS.
nom=$1; app=$2; env=$3
pid=""
if [ "$app" != "-" ]; then
  env "$env" "$app" > app.log 2>&1 & pid=$!
  sleep 9
fi
sudo powermetrics --samplers tasks -i 12000 -n 1 --show-process-gpu > p.txt 2> perr.txt || sudo powermetrics --samplers tasks -i 12000 -n 1 > p.txt 2> perr.txt
echo "MESURE $nom | $(grep -aE '^(Lucarne|Rebord|WindowServer|coreaudiod|ALL_TASKS)' p.txt | awk '{n=$1; $1=""; printf "%s:%s | ", n, $0}')"
[ -n "$pid" ] && { grep -a SONDE app.log | tail -1; kill $pid; wait $pid 2>/dev/null; sleep 1; }
true
