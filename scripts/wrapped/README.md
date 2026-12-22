# Monthly "wrapped" video

Turns the live Trygg data for one child into a vertical (1080x1920) Spotify-Wrapped
style video: diaper summary and a report card on last month's projections, weight
gain, feeding, photos, and an optional bonus clip with sound.

```
scripts/wrapped/run.sh <month> [--no-fetch] [--stills] [--save-state]
```

`<month>` is a folder in `months/` that holds a `config.json`
(copy `months/astrid-2mo/config.json` and edit it).

| Step | File | What it does |
| --- | --- | --- |
| 1 | `stats.sh` + `stats.exs` | Runs a read-only (READ ONLY transaction) query in the production release over `fly ssh` and writes `stats.json`. |
| 2 | `build_data.py` | Computes every number and caption into `data.js`, scores last month's projections, writes the next baseline. |
| 3 | `prep_photos.py` | Rotates/crops the source photos to 3:4 into `assets/`. |
| 4 | `template/wrapped.html` + `render.cjs` | Steps the canvas timeline frame by frame in headless Chrome, encodes with ffmpeg. |
| 5 | `compose.sh` | Appends the bonus clip (rotated if needed) with its original sound. |

Output: `months/<month>/out/<month>.mp4`.

## Each month

1. `fly auth whoami` must be the account that owns the `trygg` app (`fly status -a trygg` works). If not: `fly auth login`.
2. Copy last month's `months/<child>-<n>mo/config.json`, point `photos.sources` at the new photos, set captions, the compare pair, and the clip.
3. `run.sh <month> --stills` and look at the per-scene PNGs in `out/`. Fix crops and captions.
4. `run.sh <month> --no-fetch --save-state` for the final cut. `--save-state` records today's totals in
   `~/.config/trygg-wrapped/<child>.json`. That file is what next month's report card scores,
   so only pass it on the final run.

## config.json

```jsonc
{
  "child": "Astrid",
  "age_title": "3 months",             // optional, derived from the birth date
  "eyebrow": "THREE MONTHS OLD TODAY", // optional; the date is appended
  "big_milestones": [500, 1000, 1500, 2000, 3000],  // optional, for "next up"
  "stats_milestones": [100, 250, 500, 1000, 1500],  // optional, diaper counts to look up
  "photos": {
    "sources": { "name": { "src": "~/path.jpg", "rotate": "cw|ccw|180", "crop": "w:h:x:y" } },
    "intro": "name",
    "interludes": [{ "photo": "name", "caption": "...", "bg": "pumpkin|ink|sky|butter|blue|paper", "after": "shift" }],
    "compare": { "left": { "photo": "name", "label": "2 months" }, "right": { "photo": "name", "label": "3 months" } },
    "outro": ["name", "name", "name"]
  },
  "clip": { "src": "~/path.mp4", "rotate": "cw|ccw|none" },
  "hide": ["diapers"]                  // optional; drop a topic from the video
}
```

(Comments are for this README only; `config.json` must be plain JSON.)

`hide` leaves topics out entirely. `"diapers"` drops the diapers, report-card and poo-trend scenes, the diaper
chip on the photo-less intro, and the diaper figures from `data.js`, so nothing about diapers can appear on screen.
The totals are still computed for the next baseline, so a hidden month does not break next month's report card.

`after` names a scene: `intro, diapers, report, shift, weightHero, weightChart, compare, feedHero, feedChart, feedFun`.
Scenes with no data are dropped (no weights, no bottles, no earlier baseline for the report card).

## Rules of thumb

- Photos: crop tight to the baby. Skip photos with other people's faces, logos or bystanders.
- Every figure on screen comes from `build_data.py`. Do not hard-code numbers or claims in the template.
- Photo sources, `stats.json`, outputs and `data.js` are not tracked (see `.gitignore`); only `config.json` is.
- `render.cjs` needs Google Chrome (`CHROME=...` to override) and `ffmpeg`. First run does `npm install`.
