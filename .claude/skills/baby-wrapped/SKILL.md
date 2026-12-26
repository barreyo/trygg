---
name: baby-wrapped
description: Build the monthly or milestone "wrapped" video for a child in Trygg (diaper summary, report card on last month's projections, weight gain, feeding, photos, bonus clip). Use when the user asks for a wrapped video, a month/milestone recap, or social-media stats for the baby.
---

# Baby "wrapped" video

The pipeline lives in `scripts/wrapped/` (read its README first). It pulls fresh stats
from production, computes every number, and renders a 1080x1920 MP4. Your job is the
parts that need judgment: sign-in, config, photos, review, and delivery.

## 1. Preconditions

- `fly auth whoami` must be the account that owns `trygg`, and `fly status -a trygg` must work.
  If not, ask the user to run `fly auth login` themselves and sign in as that account. Do not
  go looking for other tokens and do not switch accounts for them.
- The stats query is read-only (READ ONLY transaction). If the user explicitly asks you to run it,
  run it. If the harness blocks `fly ssh`, stop and hand the user the command.
- `ffmpeg` and Google Chrome are required. node via asdf can fail outside a configured dir;
  `run.sh` falls back to `/opt/homebrew/bin`.

## 2. Gather from the user

- Which milestone (age, or a count like "100 days"). Set `age_title` / `eyebrow` if it is not a plain month.
- Photos (paths; pasted images are saved under the session's `images/` dir) and an optional clip.
- Which photos are the previous-month and current-month "compare" pair. If you are guessing which
  photo is the most recent, say so in your reply so the user can swap it.
- Captions for interlude photos (e.g. a holiday).

## 3. Set up the month

1. Make `scripts/wrapped/months/<child>-<n>mo/config.json` from `months/astrid-2mo/config.json` (only the config is needed).
2. Edit it. Photos with other people in them get a tight `crop` (`w:h:x:y`, applied after
   `rotate`) onto the baby, or are skipped. Rotate sideways phone photos/clips (`cw`/`ccw`).
3. Check `~/.config/trygg-wrapped/<child>.json` exists. It is last month's baseline for the report card.
   Without it the report-card scene is simply omitted.

## 4. Build and review

1. `scripts/wrapped/run.sh <month> --stills` (fetches stats). Look at the PNGs in `months/<month>/out/`
   (build a contact sheet with ffmpeg `hstack` if useful). Fix crops, captions, overflow.
2. Check the numbers against `months/<month>/stats.json` yourself before delivering. Typical traps:
   elapsed days vs. days-with-an-entry (the first 2-month cut said "62 days"; it was 61), partial weeks,
   and claims the data does not support ("one a day" for vitamin D drops). Only state what the data shows.
3. `scripts/wrapped/run.sh <month> --no-fetch --save-state` for the final cut. `--save-state` overwrites
   the baseline, so use it only once the video is final.
4. Deliver `months/<month>/out/<month>.mp4` with SendUserFile (`display: render`).

## 5. Privacy and tone

- Per-caregiver splits are off by default; the only attribution is "logged by the button".
- Crop out adults, bystanders and logos. Do not publish anything: the video is a file for the user.
- Say plainly what you assumed (photo order, which photo is current) and what the report card scored.

## Extending

New scenes go in `template/wrapped.html` (add to `SCENE_DEFS`) with their numbers computed in
`build_data.py` and the scene id appended to `order` there. Keep the template free of hard-coded figures.
