#!/usr/bin/env bash
# Runs stats.exs (read-only) inside the live Fly release and writes the JSON.
#
#   scripts/wrapped/stats.sh <child name> <out.json> [milestones, comma separated]
#
# Needs `fly` signed in as the account that owns the `trygg` app
# (`fly status -a trygg` must work). The query runs in a READ ONLY transaction.
set -euo pipefail

child="${1:?usage: stats.sh <child name> <out.json> [milestones]}"
out="${2:?usage: stats.sh <child name> <out.json> [milestones]}"
milestones="${3:-100,250,500,750,1000,1250,1500,2000,2500,3000,4000,5000}"

if ! [[ "$child" =~ ^[A-Za-z][A-Za-z\ \'-]*$ ]]; then
  echo "child name must be letters, spaces, apostrophes or hyphens" >&2; exit 1
fi
if ! [[ "$milestones" =~ ^[0-9]+(,[0-9]+)*$ ]]; then
  echo "milestones must be a comma separated list of integers" >&2; exit 1
fi

if ! fly status -a trygg >/dev/null 2>&1; then
  echo "fly can't see the trygg app. Run 'fly auth whoami' and 'fly auth login' as the account that owns it." >&2
  exit 2
fi

here="$(cd "$(dirname "$0")" && pwd)"
script="$(sed -e "s/__CHILD_NAME__/${child//\'/}/" -e "s/__MILESTONES__/${milestones}/" "$here/stats.exs")"
b64="$(printf '%s' "$script" | base64 | tr -d '\n')"

raw="$(mktemp)"
trap 'rm -f "$raw"' EXIT
fly ssh console -a trygg -C "/app/bin/trygg rpc 'Code.eval_string(Base.decode64!(\"$b64\"))'" > "$raw"

# fly prints a "Connecting to ..." line before the JSON.
python3 -I -c '
import json, sys
t = open(sys.argv[1]).read()
d = json.loads(t[t.index("{"):])
json.dump(d, open(sys.argv[2], "w"), indent=1)
' "$raw" "$out"

echo "wrote $out"
