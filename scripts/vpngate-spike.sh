#!/usr/bin/env bash
# Manual spike only (workflow_dispatch): can this GitHub-hosted VM open a
# VPNGate OpenVPN tunnel, does the exit IP change, and how fast does
# ozone.bg answer through it? No scheduled runs, no repository writes.
set -u

WORK=/tmp/vpngate-spike
mkdir -p "$WORK"
UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:133.0) Gecko/20100101 Firefox/133.0"

echo "== installing openvpn =="
sudo apt-get update -qq
sudo apt-get install -y -qq openvpn >/dev/null 2>&1 || true
openvpn --version | head -n 1

BASELINE=$(curl -s --max-time 10 https://api.ipify.org?format=json | sed -n 's/.*"ip":"\([^"]*\)".*/\1/p')
echo "baseline_exit=$BASELINE"
[ -n "$BASELINE" ] || { echo "SPIKE_RESULT fail=no-baseline"; exit 1; }

echo "== fetching VPNGate OpenVPN server list =="
curl -sL --max-time 30 "https://www.vpngate.net/api/iphone/" -o "$WORK/api.csv"
wc -l "$WORK/api.csv"

python3 - "$WORK" <<'PY'
import csv, json, sys
work = sys.argv[1]
rank = {"RO":0,"NL":0,"DE":1,"FR":2,"PL":2,"GB":2,"US":3,"JP":4,"KR":4}
rows = []
with open(f"{work}/api.csv", newline="", encoding="utf-8", errors="ignore") as f:
    for line in f:
        if not line.strip() or line.startswith("*") or line.startswith("#"):
            continue
        parts = line.rstrip("\n").split(",")
        if len(parts) < 10:
            continue
        try:
            score = int(parts[2])
        except ValueError:
            continue
        rows.append({
            "ip": parts[1], "score": score, "speed": int(parts[4] or 0),
            "country": parts[6], "sessions": parts[7], "config_b64": parts[-1].strip(),
        })
rows.sort(key=lambda r: (rank.get(r["country"], 5), -r["score"]))
picked, seen_countries = [], set()
for r in rows:
    if r["country"] in seen_countries:
        continue
    seen_countries.add(r["country"])
    picked.append(r)
    if len(picked) >= 8:
        break
if len(picked) < 8:
    picked_countries = {r["country"] for r in picked}
    second = {}
    for r in rows:
        if r["country"] in picked_countries and second.get(r["country"], 0) < 1:
            second[r["country"]] = 1
            picked.append(r)
            if len(picked) >= 8:
                break
import base64
manifest = []
for i, r in enumerate(picked):
    cfg = base64.b64decode(r["config_b64"]).decode("utf-8", "ignore")
    path = f"{work}/cand-{i}.ovpn"
    with open(path, "w") as f:
        f.write(cfg)
    manifest.append({"idx": i, "country": r["country"], "ip": r["ip"], "score": r["score"],
                     "speedMbps": round(r["speed"] / 1e6), "sessions": r["sessions"], "config": path})
with open(f"{work}/manifest.json", "w") as f:
    json.dump(manifest, f, indent=2)
for m in manifest:
    print(f"candidate country={m['country']} ip={m['ip']} score={m['score']} speedMbps={m['speedMbps']} sessions={m['sessions']}")
PY

printf "vpn\nvpn\n" > "$WORK/auth.txt"
chmod 600 "$WORK/auth.txt"

kill_tunnel() {
  sudo pkill -x openvpn 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    ip link show tun0 >/dev/null 2>&1 || break
    sleep 1
  done
}

probe() {
  # $1 = label, $2 = url, $3 = max-time
  curl -sL --max-time "$3" --connect-timeout 6 -A "$UA" -o /dev/null \
    -w "$1 http=%{http_code} time=%{time_total}s size=%{size_download}B
" "$2" 2>/dev/null || echo "$1 FAIL"
}

RESULT="fail=no-candidate-passed"
CAND_COUNT=$(python3 -c "import json;print(len(json.load(open('$WORK/manifest.json'))))")

for i in $(seq 0 $((CAND_COUNT - 1))); do
  META=$(python3 -c "import json;m=json.load(open('$WORK/manifest.json'))[$i];print(m['country'],m['ip'],m['score'],m['sessions'])")
  echo "== candidate $i: $META =="
  grep -vE '^[[:space:]]*(auth-user-pass|daemon)([[:space:]]|$)' "$WORK/cand-$i.ovpn" > "$WORK/cand-$i.clean.ovpn" || true
  rm -f "$WORK/openvpn.log"
  sudo openvpn --config "$WORK/cand-$i.clean.ovpn" --auth-user-pass "$WORK/auth.txt" \
    --connect-retry-max 1 --daemon --log "$WORK/openvpn.log" >/dev/null 2>&1 || true

  COMPLETED=0
  for _ in $(seq 1 10); do
    if sudo grep -q "Initialization Sequence Completed" "$WORK/openvpn.log" 2>/dev/null; then
      COMPLETED=1; break
    fi
    pgrep -x openvpn >/dev/null || break
    sleep 2
  done

  if [ "$COMPLETED" != "1" ]; then
    echo "tunnel=FAIL"
    kill_tunnel
    sudo tail -n 12 "$WORK/openvpn.log" 2>/dev/null | sed 's/^/LOG| /' || true
    continue
  fi

  EXIT_IP=$(curl -s --max-time 10 https://api.ipify.org?format=json | sed -n 's/.*"ip":"\([^"]*\)".*/\1/p')
  if [ -z "$EXIT_IP" ] || [ "$EXIT_IP" = "$BASELINE" ]; then
    echo "tunnel=FAIL exit-unchanged=$EXIT_IP"
    kill_tunnel
    sudo tail -n 12 "$WORK/openvpn.log" 2>/dev/null | sed 's/^/LOG| /' || true
    continue
  fi
  echo "tunnel=OK exit=$EXIT_IP baseline=$BASELINE"
  curl -s --max-time 10 "http://ip-api.com/json/$EXIT_IP?fields=status,countryCode,isp,as,mobile,proxy,hosting,query" || true
  echo
  probe "imot" "https://www.imot.bg/" 15

  OZONE_LINE=$(probe "ozone" "https://www.ozone.bg/" 20)
  echo "$OZONE_LINE"
  OZONE_CODE=$(echo "$OZONE_LINE" | sed -n 's/.*http=\([0-9]*\).*/\1/p')
  OZONE_TIME=$(echo "$OZONE_LINE" | sed -n 's/.*time=\([0-9.]*\)s.*/\1/p')
  kill_tunnel

  if [ "$OZONE_CODE" = "200" ] && awk "BEGIN{exit !($OZONE_TIME <= 10)}"; then
    RESULT="pass country=$(echo $META | cut -d' ' -f1) server_ip=$(echo $META | cut -d' ' -f2) exit_ip=$EXIT_IP ozone_time=${OZONE_TIME}s"
    echo "SPIKE_RESULT $RESULT"
    exit 0
  fi
  echo "candidate usable=no (ozone code=${OZONE_CODE:-?} time=${OZONE_TIME:-?})"
done

echo "SPIKE_RESULT $RESULT"
exit 1
