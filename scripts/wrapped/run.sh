#!/usr/bin/env bash
# Builds a month's "wrapped" video end to end.
#
#   scripts/wrapped/run.sh <month> [--no-fetch] [--stills] [--save-state]
#
#   <month>       a folder under scripts/wrapped/months/ holding config.json
#   --no-fetch    reuse months/<month>/stats.json instead of querying production
#   --stills      stop after writing one PNG per scene (fast layout check)
#   --save-state  after a successful run, record today's totals as the baseline that
#                 next month's report card scores. Only pass this on the final run.
#
# Output: months/<month>/out/<month>.mp4
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
month="${1:?usage: run.sh <month> [--no-fetch] [--stills] [--save-state]}"; shift || true
fetch=1; stills=0; save_state=0
for a in "$@"; do
  case "$a" in
    --no-fetch) fetch=0 ;; --stills) stills=1 ;; --save-state) save_state=1 ;;
    *) echo "unknown option $a" >&2; exit 1 ;;
  esac
done

dir="$here/months/$month"
config="$dir/config.json"
[ -f "$config" ] || { echo "missing $config" >&2; exit 1; }

# asdf's node shim errors in directories without a .tool-versions; fall back to Homebrew.
if ! node -v >/dev/null 2>&1; then export PATH="/opt/homebrew/bin:$PATH"; fi
command -v ffmpeg >/dev/null || { echo "ffmpeg is required" >&2; exit 1; }

child="$(python3 -I -c "import json,sys; print(json.load(open(sys.argv[1]))['child'])" "$config")"
slug="$(printf '%s' "$child" | tr '[:upper:] ' '[:lower:]-')"
state_dir="${WRAPPED_STATE_DIR:-$HOME/.config/trygg-wrapped}"
state="$state_dir/$slug.json"
mkdir -p "$state_dir" "$dir/out"

[ -d "$here/node_modules/puppeteer-core" ] || (cd "$here" && npm install --no-audit --no-fund)

if [ "$fetch" = 1 ]; then
  milestones="$(python3 -I -c "import json,sys; print(','.join(map(str, json.load(open(sys.argv[1])).get('stats_milestones', [100,250,500,750,1000,1250,1500,2000,2500,3000,4000,5000]))))" "$config")"
  "$here/stats.sh" "$child" "$dir/stats.json" "$milestones"
fi
[ -f "$dir/stats.json" ] || { echo "no stats.json; run without --no-fetch" >&2; exit 1; }

python3 -I "$here/build_data.py" "$dir/stats.json" "$config" "$dir/data.js" --state "$state" --next-state "$dir/state.next.json"
cp "$here/template/wrapped.html" "$dir/wrapped.html"
python3 -I "$here/prep_photos.py" "$config" "$dir/assets"

if [ "$stills" = 1 ]; then
  ONLY_SCENE_ENDS=1 node "$here/render.cjs" "$dir" "$dir/out/stills.mp4"
  echo "stills in $dir/out/"; exit 0
fi

node "$here/render.cjs" "$dir" "$dir/out/main.mp4" 30
clip="$(python3 -I -c "import json,sys; c=json.load(open(sys.argv[1])).get('clip') or {}; import os; print(os.path.expanduser(c.get('src','')))" "$config")"
rotate="$(python3 -I -c "import json,sys; print((json.load(open(sys.argv[1])).get('clip') or {}).get('rotate','none'))" "$config")"
"$here/compose.sh" "$dir/out/main.mp4" "$dir/out/$month.mp4" "$clip" "$rotate"

if [ "$save_state" = 1 ]; then
  cp "$dir/state.next.json" "$state"
  echo "saved baseline to $state"
else
  echo "(baseline not updated; re-run with --save-state when this is the final cut)"
fi
echo "done: $dir/out/$month.mp4"
