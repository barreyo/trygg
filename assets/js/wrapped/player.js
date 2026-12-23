// The monthly "wrapped" video, drawn on a canvas.
//
// `createWrapped(canvas, data)` returns `{total, draw(t)}`. `data` is the report
// built server-side (Trygg.Wrapped.Builder / Spotlights): every number and
// caption on screen comes from it, and it also says which scenes to play, in
// what order, in which color theme and with which transition. Nothing here is
// specific to one child or month. `draw(t)` renders the state at `t` seconds and
// never reads the clock, so the player can scrub, loop and record it.
//
// Canvas is 1080x1920 (9:16). The content sits in the Reels/TikTok safe zone,
// roughly y 260-1500 once the 80px shift in `draw` is applied.

const W = 1080
const H = 1920
const FALLBACK_FONT =
  'ui-rounded, "SF Pro Rounded", system-ui, -apple-system, "Segoe UI", Roboto, sans-serif'
const EMOJI_FONT = '"Apple Color Emoji", "Segoe UI Emoji", "Noto Color Emoji", sans-serif'

// One theme per month, rotating. `accent` is the hero color (headline numbers,
// chart lines, the weight scene's background); `dark` is the night-sky scenes.
const THEMES = [
  {butter: "#fbe39a", sky: "#cfe1fb", accent: "#2f6fdb", dark: "#12203a", paper: "#f6f8fc", ink: "#12203a"},
  {butter: "#ffd3ea", sky: "#e9d8ff", accent: "#d0307f", dark: "#2b1238", paper: "#fff7fb", ink: "#2b1238"},
  {butter: "#c6f1da", sky: "#d4eef6", accent: "#0c8a68", dark: "#0b2e2a", paper: "#f4fbf8", ink: "#0b2e2a"},
  {butter: "#ffd9a6", sky: "#ffc8bd", accent: "#d93f25", dark: "#3a1410", paper: "#fff8f2", ink: "#3a1410"},
  {butter: "#e6dbff", sky: "#d3e2ff", accent: "#6a3ddb", dark: "#1e1445", paper: "#f8f6ff", ink: "#1e1445"},
  {butter: "#f3f6a6", sky: "#c9f2df", accent: "#2a8f35", dark: "#12301a", paper: "#fafdf0", ink: "#12301a"},
  // The birthday edition's own party colors (index 6; months only rotate 0-5).
  {butter: "#ffe27a", sky: "#ffd6e8", accent: "#e0245e", dark: "#1b1038", paper: "#fff9ef", ink: "#1b1038"},
]
// A recap that lands near a holiday swaps in the holiday's palette (months only;
// the birthday edition keeps its party colors) and gets falling decorations.
const HOLIDAY_THEMES = {
  christmas: {butter: "#fbd5d5", sky: "#d4eedd", accent: "#c0262d", dark: "#0f2f20", paper: "#fff9f5", ink: "#0f2f20"},
  halloween: {butter: "#ffd08a", sky: "#e3d3f5", accent: "#e8640c", dark: "#1a1024", paper: "#fff6ec", ink: "#1a1024"},
  thanksgiving: {butter: "#f6d9a0", sky: "#f3d9c4", accent: "#b5541c", dark: "#3a1f10", paper: "#fff8ee", ink: "#3a1f10"},
  midsummer: {butter: "#fff1a8", sky: "#d3ecff", accent: "#1d6fd1", dark: "#10305a", paper: "#fffdf0", ink: "#10305a"},
  july4: {butter: "#ffe3e3", sky: "#d6e4ff", accent: "#c8202f", dark: "#0f1f4f", paper: "#fbfcff", ink: "#0f1f4f"},
  easter: {butter: "#fff0b3", sky: "#e8d9ff", accent: "#8a4fd6", dark: "#2d1b4e", paper: "#fbf8ff", ink: "#2d1b4e"},
  valentines: {butter: "#ffd0e0", sky: "#ffe0ea", accent: "#d6246e", dark: "#3a0f22", paper: "#fff7fa", ink: "#3a0f22"},
  newyear: {butter: "#f6e7a1", sky: "#d6d9ff", accent: "#a87b00", dark: "#0d1020", paper: "#fffcf0", ink: "#0d1020"},
}
// What drifts across every scene: `fall` from the top, `rise` from the bottom,
// `float` sideways (bats), `fireworks` bursts. Fireworks also carry sparkle colors.
const HOLIDAY_FX = {
  christmas: {kind: "fall", glyphs: ["❄️", "❄️", "❄️", "⭐"], n: 16, speed: [110, 200]},
  halloween: {kind: "float", glyphs: ["🦇", "🦇", "🎃", "👻"], n: 9, speed: [90, 160]},
  thanksgiving: {kind: "fall", glyphs: ["🍂", "🍁", "🍂"], n: 14, speed: [90, 170]},
  midsummer: {kind: "fall", glyphs: ["🌼", "🌸", "🌼", "🍓"], n: 12, speed: [60, 120]},
  valentines: {kind: "rise", glyphs: ["💕", "💗", "💘", "💖"], n: 12, speed: [90, 170]},
  easter: {kind: "fall", glyphs: ["🌷", "🥚", "🐣", "🌸"], n: 12, speed: [70, 130]},
  july4: {kind: "fireworks", colors: ["#ff3b4a", "#ffffff", "#3a7bff", "#ffd23a"]},
  newyear: {kind: "fireworks", colors: ["#ffd23a", "#ffffff", "#ffb3d1", "#9ad0ff"], glyphs: ["✨"], n: 8, speed: [60, 110]},
}
// Months with no holiday take their season's palette instead (two variants per
// season so consecutive months differ) and a light fall of seasonal emoji.
const SEASON_THEMES = {
  winter: [
    {butter: "#dcecff", sky: "#e9f2ff", accent: "#2a6fd6", dark: "#0f2340", paper: "#f6faff", ink: "#0f2340"},
    {butter: "#e6e0ff", sky: "#d5e6f7", accent: "#5a4bd6", dark: "#1a1740", paper: "#f8f7ff", ink: "#1a1740"},
  ],
  spring: [
    {butter: "#ffe1ee", sky: "#e8f6e0", accent: "#d6458a", dark: "#3a1530", paper: "#fff8fb", ink: "#3a1530"},
    {butter: "#e2f5c8", sky: "#ffe4f0", accent: "#3f9e4a", dark: "#16341d", paper: "#fbfff4", ink: "#16341d"},
  ],
  summer: [
    {butter: "#fff0a0", sky: "#cdeeff", accent: "#f26a1b", dark: "#0f3050", paper: "#fffdf0", ink: "#0f3050"},
    {butter: "#ffd9a0", sky: "#c8f2e6", accent: "#0aa0a0", dark: "#0c3a3a", paper: "#fffaf0", ink: "#0c3a3a"},
  ],
  autumn: [
    {butter: "#ffd9a0", sky: "#f5dcc8", accent: "#c2551a", dark: "#3a1f10", paper: "#fff7ee", ink: "#3a1f10"},
    {butter: "#f0e0a8", sky: "#e8d8c0", accent: "#8a6a10", dark: "#2a2410", paper: "#fffcee", ink: "#2a2410"},
  ],
}
const SEASON_KIND = {winter: "fall", spring: "fall", summer: "rise", autumn: "fall"}
// Diaper kinds keep their own colors whatever the theme.
const KIND = {pee: "#2f6fdb", peeSoft: "#6aa3f5", mixed: "#e0a21b", poo: "#a4511f"}

const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v))
const eo = (v) => 1 - Math.pow(1 - clamp(v), 3)
const eob = (v) => {
  v = clamp(v)
  const c1 = 1.70158
  const c3 = c1 + 1
  return 1 + c3 * Math.pow(v - 1, 3) + c1 * Math.pow(v - 1, 2)
}
const seg = (lt, d, dur = 0.7) => clamp((lt - d) / dur)
const fixed = (v, n) => (Math.round(v * Math.pow(10, n) + 1e-6) / Math.pow(10, n)).toFixed(n)
const commas = (n) => Math.round(n).toString().replace(/\B(?=(\d{3})+(?!\d))/g, ",")
// Deterministic "random": the same i always gives the same number in [0, 1).
const rand = (i) => {
  const s = Math.sin(i * 127.1 + 311.7) * 43758.5453
  return s - Math.floor(s)
}
const rgba = (hex, a) => {
  const n = parseInt(hex.slice(1), 16)
  return `rgba(${(n >> 16) & 255},${(n >> 8) & 255},${n & 255},${a})`
}

// Scene lengths in seconds (some grow with their content, see `defs`).
const LEN = {
  intro: 3.0,
  diapers: 3.6,
  shift: 3.8,
  diaperTower: 4.6,
  busiestDay: 4.8,
  weightHero: 3.4,
  weightChart: 4.6,
  butter: 4.6,
  feedHero: 3.4,
  feedChart: 4.0,
  feedFun: 3.4,
  milkBath: 4.4,
  clock24: 4.8,
  sleepStretch: 4.6,
  ageUnits: 4.8,
  logDay: 5.2,
  quietNight: 5.2,
  howWeLog: 4.4,
  outro: 4.0,
  yearIntro: 4.4,
  yearMonths: 5.4,
  yearProjection: 6.0,
  yearGrowth: 4.6,
  yearOutro: 6.0,
}
const TRANSITION = 0.6

export function createWrapped(canvas, DATA, opts = {}) {
  const x = canvas.getContext("2d")
  // D draws headlines and big numbers, B the small captions.
  const B = opts.font || FALLBACK_FONT
  const D = opts.display || B
  const HOL = DATA.holiday || null
  const base = THEMES[(DATA.theme || 0) % THEMES.length]
  const SEA = !HOL && DATA.edition !== "year" && DATA.season && SEASON_THEMES[DATA.season.id] ? DATA.season : null
  const T =
    HOL && DATA.edition !== "year" && HOLIDAY_THEMES[HOL.id]
      ? {...base, ...HOLIDAY_THEMES[HOL.id]}
      : SEA
        ? {...base, ...SEASON_THEMES[SEA.id][(DATA.months || 0) % 2]}
        : base
  const FX = HOL
    ? HOLIDAY_FX[HOL.id]
    : SEA
      ? {kind: SEASON_KIND[SEA.id], glyphs: SEA.emojis, n: 8, speed: [55, 110], alpha: 0.55}
      : null
  // The narrator's captions: the data may override a scene's title.
  const cap = (key, fallback) => (DATA.captions && DATA.captions[key]) || fallback
  const S = DATA.scenes || {}
  const confettiColors = (FX && FX.colors) || [T.accent, "#f0b43c", "#ffffff", KIND.peeSoft, "#ff7a9c"]
  const holEmoji = (i) => (HOL ? HOL.emojis[i % HOL.emojis.length] : null)

  // ------------------------------------------------------------ drawing kit
  // Background plus a few big soft shapes drifting upward, so no scene is static.
  function bg(color, lt = 0, tint = "rgba(255,255,255,0.12)") {
    x.fillStyle = color
    x.fillRect(-100, -300, W + 200, H + 600)
    for (let i = 0; i < 7; i++) {
      const r = 90 + rand(i + 3) * 170
      const cx = rand(i + 11) * W + Math.sin(lt * 0.5 + i) * 40
      const cy = H - ((lt * (22 + rand(i + 20) * 30) + rand(i + 30) * (H + 400)) % (H + 400)) + 100
      x.fillStyle = tint
      x.beginPath()
      x.arc(cx, cy, r, 0, 7)
      x.fill()
    }
  }
  const tintFor = (color) => (color === T.dark ? "rgba(255,255,255,0.05)" : "rgba(255,255,255,0.28)")

  function text(s, px, py, size, color, o = {}) {
    const {w = 700, align = "center", font = D, a = 1, ls = 0, maxW = 0} = o
    x.save()
    x.globalAlpha *= a
    x.fillStyle = color
    x.textAlign = align
    x.textBaseline = "alphabetic"
    x.letterSpacing = ls + "px"
    x.font = `${w} ${size}px ${font}`
    if (maxW) {
      const m = x.measureText(s).width
      if (m > maxW) x.font = `${w} ${(size * maxW) / m}px ${font}`
    }
    x.fillText(s, px, py)
    x.restore()
  }

  // Text that slides up and fades in at `delay` seconds into the scene.
  function rt(s, px, py, size, color, lt, delay, o = {}) {
    const p = eo(seg(lt, delay))
    text(s, px, py + (1 - p) * 50, size, color, {...o, a: (o.a ?? 1) * p})
  }

  // Fixed-advance digits so count-ups do not jitter; '.' and ',' are narrow.
  function num(s, cx, py, size, color, o = {}) {
    const {w = 800, a = 1} = o
    x.save()
    x.globalAlpha *= a
    x.fillStyle = color
    x.font = `${w} ${size}px ${D}`
    x.textAlign = "center"
    x.letterSpacing = "0px"
    const w0 = x.measureText("0").width
    const adv = (ch) => (ch === "." || ch === "," ? w0 * 0.42 : ch === " " ? w0 * 0.4 : w0 * 0.97)
    const total = [...s].reduce((t, ch) => t + adv(ch), 0)
    let px = cx - total / 2
    for (const ch of s) {
      x.fillText(ch, px + adv(ch) / 2, py)
      px += adv(ch)
    }
    x.restore()
  }

  function emoji(ch, cx, cy, size, o = {}) {
    const {a = 1, rot = 0, scale = 1} = o
    if (a <= 0.001 || scale <= 0.001) return
    x.save()
    x.globalAlpha *= a
    // color glyphs still pick up the fill's alpha, so reset it to opaque
    x.fillStyle = "#000"
    x.translate(cx, cy)
    x.rotate(rot)
    x.scale(scale, scale)
    x.font = `${size}px ${EMOJI_FONT}`
    x.textAlign = "center"
    x.textBaseline = "middle"
    x.fillText(ch, 0, 0)
    x.restore()
  }

  function rrect(px, py, w, h, r, color) {
    x.fillStyle = color
    x.beginPath()
    x.roundRect(px, py, w, h, r)
    x.fill()
  }

  function chip(s, rx, ry, bgc, fg, a) {
    x.save()
    x.globalAlpha *= a
    x.font = "700 32px " + B
    x.letterSpacing = "0px"
    const w = x.measureText(s).width + 44
    rrect(rx - w, ry - 38, w, 54, 27, bgc)
    x.fillStyle = fg
    x.textAlign = "center"
    x.fillText(s, rx - w / 2, ry)
    x.restore()
  }

  // A burst of falling confetti starting `delay` seconds into the scene.
  function confetti(lt, delay, n = 60, dur = 2.8) {
    const t = lt - delay
    if (t <= 0 || t >= dur) return
    x.save()
    for (let i = 0; i < n; i++) {
      const r1 = rand(i * 3 + 1)
      const r2 = rand(i * 3 + 2)
      const r3 = rand(i * 3 + 3)
      const px = r1 * W + Math.sin(t * 3 + i) * 50
      const py = -80 - r2 * 300 + t * (650 + r3 * 750)
      x.globalAlpha = clamp((dur - t) / 0.6)
      x.fillStyle = confettiColors[i % confettiColors.length]
      x.save()
      x.translate(px, py)
      x.rotate(t * (2 + r3 * 7) + i)
      x.fillRect(-9, -5, 18 + r2 * 14, 10 + r1 * 6)
      x.restore()
    }
    x.restore()
  }

  // Holiday decorations over every scene, driven by the whole video's clock so
  // they keep drifting across cuts instead of restarting with each scene.
  function ambient(t) {
    if (!FX) return
    if (FX.kind === "fireworks") {
      for (let k = 0; k < 3; k++) {
        const cycle = 2.4
        const u = t + k * 0.8
        const n = Math.floor(u / cycle)
        const p = (u % cycle) / 1.5
        if (p > 1) continue
        const bx = 140 + rand(n * 7 + k) * 800
        const by = 330 + rand(n * 11 + k) * 560
        x.save()
        for (let i = 0; i < 24; i++) {
          const a = (i / 24) * Math.PI * 2
          const r = 20 + eo(p) * (150 + rand(i + n) * 80)
          x.strokeStyle = confettiColors[(i + n + k) % confettiColors.length]
          x.globalAlpha = clamp(1.5 - p * 1.5)
          x.lineWidth = 7
          x.lineCap = "round"
          x.beginPath()
          x.moveTo(bx + Math.cos(a) * (r - 34), by + Math.sin(a) * (r - 34))
          x.lineTo(bx + Math.cos(a) * r, by + Math.sin(a) * r)
          x.stroke()
        }
        x.restore()
      }
    }
    const glyphs = FX.glyphs
    if (!glyphs) return
    for (let i = 0; i < FX.n; i++) {
      const sp = FX.speed[0] + rand(i + 300) * (FX.speed[1] - FX.speed[0])
      const size = 46 + rand(i + 400) * 44
      const off = rand(i + 500) * (H + 300)
      const g = glyphs[i % glyphs.length]
      let px
      let py
      if (FX.kind === "float") {
        px = ((t * sp + off * 1.5) % (W + 240)) - 120
        py = 260 + rand(i + 600) * 1200 + Math.sin(t * 2 + i) * 50
      } else {
        const lane = rand(i + 200) * W
        px = lane + Math.sin(t * 1.2 + i) * 45
        const run = (t * sp + off) % (H + 300)
        py = FX.kind === "rise" ? H + 100 - run : run - 150
      }
      emoji(g, px, py, size, {a: FX.alpha || 0.9, rot: Math.sin(t * 1.5 + i) * 0.35})
    }
  }

  // "🎄 Merry Christmas! 🎄" pill, popping in at `delay` seconds.
  function ribbon(lt, py, delay = 1.6) {
    if (!HOL) return
    const p = eob(seg(lt, delay, 0.6))
    if (p <= 0) return
    const label = HOL.greeting + "!"
    x.save()
    x.translate(540, py)
    x.scale(p, p)
    x.font = `800 54px ${D}`
    x.letterSpacing = "0px"
    const w = Math.min(x.measureText(label).width + 220, 960)
    rrect(-w / 2, -52, w, 104, 52, T.dark)
    x.restore()
    text(label, 540, py + 19, 54, "#ffffff", {w: 800, a: clamp(p), maxW: 740})
    emoji(holEmoji(0), 540 - w / 2 + 62, py + 2, 62, {scale: p, rot: Math.sin(lt * 4) * 0.2})
    emoji(holEmoji(1), 540 + w / 2 - 62, py + 2, 62, {scale: p, rot: -Math.sin(lt * 4) * 0.2})
  }

  // Equal-width bars across the 880px chart area.
  function barGeometry(n) {
    const gap = n > 6 ? 20 : 30
    return {gap, bw: (880 - gap * (n - 1)) / n, x0: 100}
  }

  // A soft count-up: 0 at `d`, `v` after `dur` seconds.
  const counter = (v, lt, d, dur = 1.4) => v * eo((lt - d) / dur)

  // ------------------------------------------------------------- the scenes
  function sIntro(lt) {
    bg(T.butter, lt, tintFor(T.butter))
    rt(DATA.eyebrow, 540, 300, 34, T.ink, lt, 0.1, {w: 700, font: B, ls: 4, maxW: 940, a: 0.75})
    rt(DATA.child + "'s", 540, 460, 130, T.ink, lt, 0.2, {w: 800, ls: -4, maxW: 920})
    rt(DATA.ageTitle + ",", 540, 650, 200, T.accent, lt, 0.35, {w: 800, maxW: 900, ls: -6})
    rt(DATA.tagline || "wrapped.", 540, 795, 130, T.ink, lt, 0.5, {w: 800, ls: -4, maxW: 920})
    confetti(lt, 0.2, 50)

    // A row of headline numbers, for whatever the month has.
    const Wt = DATA.weight
    const F = DATA.feeding
    const items = []
    if (DATA.diapers) items.push([DATA.diapers.total, "diapers", T.accent, 0])
    if (Wt) items.push([Wt.now, "kg", KIND.poo, 2])
    if (F) items.push([Math.round(F.litersValue), "liters of milk", "#8a6410", 0])
    const step = 880 / Math.max(items.length, 1)
    items.forEach(([v, l, col, dec], i) => {
      const cx = 100 + step * (i + 0.5)
      const shown = typeof v === "number" ? commas(counter(v, lt, 0.9 + i * 0.2, 1.4)) : fixed(counter(parseFloat(v), lt, 0.9 + i * 0.2, 1.4), dec)
      const p = eob(seg(lt, 0.9 + i * 0.2, 0.5))
      x.save()
      x.globalAlpha *= clamp(p)
      num(shown, cx, 1190, items.length > 2 ? (shown.length > 4 ? 88 : 110) : 140, col)
      x.restore()
      rt(l, cx, 1255, 38, T.ink, lt, 1.0 + i * 0.2, {w: 600, font: B, a: 0.8, maxW: step - 20})
    })
    const bob = Math.sin(lt * 4) * 12
    emoji("👶", 540, 1480 + bob, 130, {scale: eob(seg(lt, 1.3, 0.6)), rot: Math.sin(lt * 3) * 0.12})
    ribbon(lt, 1670)
  }

  function sDiapers(lt) {
    const d = DATA.diapers
    bg(T.dark, lt, tintFor(T.dark))
    rt(cap("diapers", "DIAPERS SO FAR"), 540, 400, 38, "#f1f4fa", lt, 0.05, {w: 700, font: B, ls: 6, a: 0.7, maxW: 940})
    const n = Math.round(d.total * eo((lt - 0.3) / 1.9))
    num(commas(n), 540, 930, d.total >= 1000 ? 360 : 440, T.butter, {a: eo(seg(lt, 0.2, 0.3))})
    rt(`in ${d.days} days`, 540, 1030, 84, "#ffffff", lt, 1.6, {w: 800})
    rt(`That is ${d.perDay} a day`, 540, 1115, 52, "#f1f4fa", lt, 1.9, {w: 500, font: B, a: 0.85})
    ;[
      [d.kinds.pee, "pee", KIND.peeSoft, 220, 2.2],
      [d.kinds.mixed, "mixed", "#f0b43c", 540, 2.4],
      [d.kinds.poo, "poo", "#d08a5c", 860, 2.6],
    ].forEach(([n2, l, col, cx, dl]) => {
      rt(String(n2), cx, 1330, 120, col, lt, dl, {w: 800})
      rt(l, cx, 1395, 44, "#f1f4fa", lt, dl + 0.1, {w: 600, font: B, a: 0.85})
    })
  }

  function sReport(lt) {
    const R = DATA.diapers.report
    bg(T.paper, lt, rgba(T.accent, 0.05))
    rt("REPORT CARD", 540, 310, 34, T.ink, lt, 0.05, {w: 700, font: B, ls: 6, a: 0.6})
    rt("How last month's", 540, 420, 92, T.ink, lt, 0.1, {w: 800, maxW: 920, ls: -2})
    rt("projections did", 540, 520, 92, T.ink, lt, 0.25, {w: 800, maxW: 920, ls: -2})
    R.rows.forEach(([label, proj, act, verdict, hit], i) => {
      const d = 0.9 + i * 1.3
      const y = 640 + i * 262
      const p = eo(seg(lt, d, 0.6))
      x.save()
      x.globalAlpha *= p
      x.translate(0, (1 - p) * 40)
      x.fillStyle = rgba(T.ink, 0.2)
      x.fillRect(90, y - 40, 900, 4)
      text(label, 90, y + 14, 34, T.ink, {w: 700, font: B, ls: 4, align: "left", a: 0.6})
      text("Projected", 90, y + 70, 30, T.ink, {w: 600, font: B, align: "left", a: 0.55})
      text(proj, 90, y + 140, 64, T.ink, {w: 700, align: "left", a: 0.5, maxW: 330})
      text("→", 450, y + 135, 56, T.ink, {w: 500, a: 0.4})
      text("Actual", 540, y + 70, 30, T.ink, {w: 600, font: B, align: "left", a: 0.55})
      text(act, 540, y + 150, 90, T.ink, {w: 800, align: "left", maxW: 440, ls: -2})
      x.restore()
      chip(verdict, 990, y + 14, hit ? T.accent : KIND.mixed, hit ? "#ffffff" : T.ink, eob(seg(lt, d + 0.5, 0.4)))
      if (hit) confetti(lt, d + 0.5, 18, 1.8)
    })
    if (R.footer) {
      rt(R.footer, 540, 640 + R.rows.length * 262 + 50, 40, T.ink, lt, 1.0 + R.rows.length * 1.3, {
        w: 600,
        font: B,
        a: 0.75,
        maxW: 920,
      })
    }
  }

  function sShift(lt) {
    const d = DATA.diapers
    bg(T.sky, lt, tintFor(T.sky))
    rt(d.shiftTitle[0], 540, 360, 108, T.ink, lt, 0.05, {w: 800, maxW: 920, ls: -3})
    rt(d.shiftTitle[1], 540, 470, 108, T.ink, lt, 0.2, {w: 800, maxW: 920, ls: -3})
    const cols = [KIND.pee, KIND.mixed, KIND.poo]
    const base = 1130
    const maxH = 460
    const {gap, bw, x0} = barGeometry(d.weekly.length)
    const maxTot = Math.max(...d.weekly.map((w) => w[0] + w[1] + w[2]))
    d.weekly.forEach((wk, wi) => {
      const p = eo(seg(lt, 0.5 + wi * 0.12, 0.7))
      const bx = x0 + wi * (bw + gap)
      let yy = base
      wk.forEach((v, i) => {
        const h = (v / maxTot) * maxH * p
        if (h > 1) {
          yy -= h
          rrect(bx, yy, bw, Math.max(0, h - 3), i === 2 ? [8, 8, 0, 0] : 0, cols[i])
        }
      })
      text(String(wk[0] + wk[1] + wk[2]), bx + bw / 2, yy - 18, 34, T.ink, {w: 800, a: p})
      text(d.weeklyLabels[wi], bx + bw / 2, base + 46, 30, T.ink, {w: 600, font: B, a: 0.7})
    })
    const ly = 1235
    ;[
      ["Pee", KIND.pee, 250],
      ["Mixed", KIND.mixed, 540],
      ["Poo", KIND.poo, 830],
    ].forEach(([l, col, cx]) => {
      const a = eo(seg(lt, 1.8, 0.4))
      x.save()
      x.globalAlpha *= a
      rrect(cx - 80, ly - 24, 28, 28, 6, col)
      x.restore()
      text(l, cx - 40, ly, 38, T.ink, {w: 600, font: B, align: "left", a})
    })
    rt("Poo or mixed, per day", 540, 1330, 40, T.ink, lt, 2.2, {w: 600, font: B, a: 0.85})
    rt(`${d.pooFrom} → ${d.pooTo}`, 540, 1465, 160, KIND.poo, lt, 2.5, {w: 800, ls: -3})
  }

  // Every diaper of the month, stacked, next to something tall.
  function sTower(lt) {
    const t = S.diaperTower
    bg(T.sky, lt, tintFor(T.sky))
    rt("Stack every diaper", 540, 340, 96, T.ink, lt, 0.05, {w: 800, maxW: 920, ls: -3})
    rt("on top of each other…", 540, 440, 96, T.ink, lt, 0.2, {w: 800, maxW: 920, ls: -3})
    const base = 1330
    const maxPx = 720
    const top = Math.max(t.heightValue, t.landmarkM) * 1.08
    const hs = (t.heightValue / top) * maxPx
    const hl = (t.landmarkM / top) * maxPx
    const grow = eo(seg(lt, 0.7, 2.4))
    const lp = eob(seg(lt, 0.5, 0.7))

    // the landmark: a quiet silhouette to measure against
    const lx = 640
    x.save()
    x.globalAlpha *= clamp(lp)
    rrect(lx, base - hl * lp, 260, hl * lp, [16, 16, 0, 0], rgba(T.ink, 0.18))
    x.restore()
    text(t.landmark, lx + 130, base + 56, 32, T.ink, {w: 700, font: B, a: 0.8, maxW: 300})
    text(`${fixed(t.landmarkM, t.landmarkM < 10 ? 1 : 0)} m`, lx + 130, base - hl * lp - 20, 34, T.ink, {w: 700, a: clamp(lp) * 0.7})

    // the stack: rows of diapers, rising
    const sx = 180
    const rows = 28
    const rowH = hs / rows
    for (let i = 0; i < rows; i++) {
      const rp = clamp(grow * rows - i)
      if (rp <= 0) continue
      const wob = Math.sin(i * 1.7 + lt * 2) * 5 * (1 - grow)
      rrect(sx + wob, base - (i + 1) * rowH, 260, Math.max(rowH - 2, 1) * rp, 6, i % 2 ? T.accent : rgba(T.accent, 0.78))
    }
    const curH = hs * grow
    text(`${fixed(t.heightValue * grow, 1)} m`, sx + 130, base - curH - 20, 40, T.accent, {w: 800})
    text(`${commas(t.count)} diapers`, sx + 130, base + 56, 32, T.ink, {w: 700, font: B, a: 0.8})
    x.fillStyle = rgba(T.ink, 0.25)
    x.fillRect(120, base, 840, 5)
    rt(`${t.times}× ${t.landmark}`, 540, 1520, 70, T.accent, lt, 3.0, {w: 800, maxW: 920, ls: -2})
    confetti(lt, 3.0, 36, 2.0)
  }

  function sBusiest(lt) {
    const b = S.busiestDay
    bg(T.butter, lt, tintFor(T.butter))
    rt("The busiest days", 540, 360, 100, T.ink, lt, 0.05, {w: 800, maxW: 920, ls: -3})
    const top = b.days[0][1]
    b.days.forEach(([label, n], i) => {
      const p = eo(seg(lt, 0.5 + i * 0.25, 0.7))
      const y = 470 + i * 96
      text(label, 90, y + 40, 36, T.ink, {w: 700, font: B, align: "left", a: p})
      const w = (n / top) * 560 * p
      rrect(380, y, w, 58, 14, i === 0 ? T.accent : rgba(T.accent, 0.45))
      text(String(Math.round(n * p)), 380 + w + 16, y + 42, 40, T.ink, {w: 800, align: "left", a: p})
    })
    rt(`${b.busiestWeekday}s run the show`, 540, 1050, 62, T.ink, lt, 2.0, {w: 800, maxW: 920, ls: -1})
    const base = 1400
    const names = ["M", "T", "W", "T", "F", "S", "S"]
    const mx = Math.max(...b.weekdays)
    b.weekdays.forEach((v, i) => {
      const p = eo(seg(lt, 2.2 + i * 0.1, 0.7))
      const bx = 100 + i * 128
      const h = (v / mx) * 230 * p
      const hot = v === mx
      rrect(bx, base - h, 100, h, [12, 12, 0, 0], hot ? T.accent : rgba(T.ink, 0.28))
      text(names[i], bx + 50, base + 50, 36, T.ink, {w: hot ? 800 : 600, font: B, a: hot ? 1 : 0.7})
    })
    rt("Diapers by weekday", 540, 1500, 38, T.ink, lt, 2.8, {w: 600, font: B, a: 0.8})
  }

  function sWeightHero(lt) {
    const Wt = DATA.weight
    bg(T.accent, lt, "rgba(255,255,255,0.09)")
    rt(cap("weight", "WEIGHT"), 540, 400, 38, "#ffffff", lt, 0.05, {w: 700, font: B, ls: 6, a: 0.8, maxW: 940})
    const p = eo((lt - 0.3) / 1.6)
    const str = p >= 1 ? Wt.now : fixed(Wt.startValue + (Wt.nowValue - Wt.startValue) * p, 2)
    num(str, 540, 900, 380, "#ffffff", {a: eo(seg(lt, 0.2, 0.3))})
    rt("kg", 540, 1030, 120, T.butter, lt, 1.0, {w: 800})
    rt(Wt.lbOz, 540, 1125, 62, "#ffffff", lt, 1.2, {w: 500, font: B})
    if (Wt.asOf) rt(`latest weigh-in, ${Wt.asOf}`, 540, 1195, 40, "#ffffff", lt, 1.4, {w: 500, font: B, a: 0.75})
    rt(`${Wt.startLabel === "Birth" ? "Born at" : "First reading"} ${Wt.start} kg`, 540, 1290, 54, "#ffffff", lt, 1.7, {
      w: 500,
      font: B,
      a: 0.9,
    })
    rt(Wt.gain, 540, 1385, 92, T.butter, lt, 1.9, {w: 800, maxW: 900})
  }

  function sWeightChart(lt) {
    const Wt = DATA.weight
    const pts0 = Wt.series
    bg(T.paper, lt, rgba(T.accent, 0.05))
    const title = Wt.recent ? ["Gaining about", `${Wt.recent.perDay} grams a day`] : ["Growing", "steadily"]
    rt(title[0], 540, 360, 96, T.ink, lt, 0.05, {w: 800, maxW: 920, ls: -3})
    rt(title[1], 540, 462, 96, T.ink, lt, 0.2, {w: 800, maxW: 920, ls: -3})
    const cx0 = 200
    const cw = 770
    const top = 620
    const base = 1220
    const kmin = Wt.kmin
    const kmax = Wt.kmax
    const last = Wt.lastDay
    const X = (d) => cx0 + (d / last) * cw
    const Y = (k) => base - ((k - kmin) / (kmax - kmin)) * (base - top)
    for (let k = Math.ceil(kmin); k < kmax; k++) {
      x.fillStyle = rgba(T.ink, 0.13)
      x.fillRect(190, Y(k), cw + 10, 3)
      text(k + " kg", 110, Y(k) + 10, 28, T.ink, {w: 600, font: B, align: "left", a: 0.55})
    }
    const t = last * eo(seg(lt, 0.5, 2.2))
    const pts = []
    for (let i = 0; i < pts0.length; i++) {
      if (pts0[i][0] <= t) pts.push(pts0[i])
      else {
        const a = pts0[i - 1]
        const b = pts0[i]
        const f = (t - a[0]) / (b[0] - a[0])
        pts.push([t, a[1] + (b[1] - a[1]) * f])
        break
      }
    }
    x.save()
    x.beginPath()
    x.moveTo(X(pts[0][0]), base)
    pts.forEach(([d, k]) => x.lineTo(X(d), Y(k)))
    x.lineTo(X(pts[pts.length - 1][0]), base)
    x.closePath()
    x.fillStyle = rgba(T.accent, 0.14)
    x.fill()
    x.beginPath()
    pts.forEach(([d, k], i) => (i ? x.lineTo(X(d), Y(k)) : x.moveTo(X(d), Y(k))))
    x.strokeStyle = T.accent
    x.lineWidth = 9
    x.lineJoin = "round"
    x.lineCap = "round"
    x.stroke()
    x.restore()
    const keyDays = new Set(Wt.marks.map((m) => m.d))
    pts0.forEach(([d, k]) => {
      if (d > t) return
      const key = keyDays.has(d)
      x.fillStyle = T.paper
      x.beginPath()
      x.arc(X(d), Y(k), key ? 15 : 9, 0, 7)
      x.fill()
      x.fillStyle = T.accent
      x.beginPath()
      x.arc(X(d), Y(k), key ? 10 : 5.5, 0, 7)
      x.fill()
    })
    Wt.marks.forEach((m) => {
      const a = m.kind === "start" ? eo(seg(lt, 0.7, 0.4)) : eo(clamp((t - m.d + 0.5) / 0.5))
      const px = X(m.d)
      const py = Y(m.kg)
      if (m.kind === "start") text(m.text, px + 6, py - 36, 34, T.ink, {w: 700, align: "left", a})
      else if (m.kind === "nadir") text(m.text, px - 8, py + 62, 32, T.ink, {w: 700, font: B, align: "left", a})
      else if (m.kind === "month") text(m.text, px + 22, py + 64, 34, T.ink, {w: 700, align: "left", a})
      else text(m.text, px - 14, py - 38, 46, T.accent, {w: 800, align: "right", a})
    })
    Wt.xlabels.forEach(([d, l, al]) => {
      text(l, al === "left" ? cx0 : al === "right" ? cx0 + cw : X(d), base + 56, 32, T.ink, {
        w: 600,
        font: B,
        align: al,
        a: 0.7,
      })
    })
    if (Wt.recent) rt(Wt.recent.text, 540, 1380, 54, T.ink, lt, 3.0, {w: 800, maxW: 920})
    if (Wt.regainDay != null) {
      rt(`Back above birth weight by day ${Wt.regainDay}`, 540, 1445, 40, T.ink, lt, 3.3, {
        w: 500,
        font: B,
        a: 0.8,
        maxW: 920,
      })
    }
  }

  // Weight, in sticks of butter. Birth weight is the base layer; growth pops in.
  function sButter(lt) {
    const b = S.butter
    bg(T.butter, lt, tintFor(T.butter))
    rt("Weight, in", 540, 330, 90, T.ink, lt, 0.05, {w: 800, ls: -3})
    rt("sticks of butter", 540, 430, 90, T.ink, lt, 0.2, {w: 800, ls: -3, maxW: 920})
    const cols = b.sticks <= 24 ? 6 : b.sticks <= 60 ? 8 : b.sticks <= 120 ? 12 : 16
    const rows = Math.ceil(b.sticks / cols)
    const cell = Math.min(150, 880 / cols, 700 / rows)
    const gx = 540 - (cols * cell) / 2 + cell / 2
    const gy = 500 + cell / 2
    const per = Math.min(0.045, 2.3 / b.sticks)
    for (let i = 0; i < b.sticks; i++) {
      const d = 0.7 + i * per
      const p = eob(seg(lt, d, 0.45))
      if (p <= 0) continue
      const cx = gx + (i % cols) * cell
      const cy = gy + Math.floor(i / cols) * cell
      if (i >= b.startSticks) {
        x.fillStyle = rgba(T.accent, 0.22 * clamp(p))
        x.beginPath()
        x.arc(cx, cy, cell * 0.52 * p, 0, 7)
        x.fill()
      }
      emoji("🧈", cx, cy, cell * 0.92, {scale: p, rot: (1 - p) * 0.8})
    }
    const n = Math.round(counter(b.sticks, lt, 0.7, 2.4))
    num(String(n), 540, 1300, 190, T.accent, {a: eo(seg(lt, 0.6, 0.4))})
    rt("and growing", 540, 1375, 56, T.ink, lt, 1.2, {w: 800})
    rt(`${b.startSticks} at birth, ${b.sticks - b.startSticks} more since`, 540, 1450, 44, T.ink, lt, 3.0, {
      w: 600,
      font: B,
      a: 0.85,
      maxW: 920,
    })
  }

  function sFeedHero(lt) {
    const F = DATA.feeding
    bg(T.dark, lt, tintFor(T.dark))
    rt(cap("feeding", "FEEDING"), 540, 400, 38, "#f1f4fa", lt, 0.05, {w: 700, font: B, ls: 6, a: 0.7, maxW: 940})
    const p = eo((lt - 0.3) / 1.9)
    num(p >= 1 ? F.liters : fixed(F.litersValue * p, 1), 540, 930, 400, T.butter, {a: eo(seg(lt, 0.2, 0.3))})
    rt("liters of milk", 540, 1050, 96, "#ffffff", lt, 1.7, {w: 800})
    rt(`${F.bottles} bottles in ${F.days} days`, 540, 1145, 54, "#f1f4fa", lt, 2.0, {w: 500, font: B})
    rt(`About ${F.gallons} gallons`, 540, 1215, 46, "#f1f4fa", lt, 2.2, {w: 500, font: B, a: 0.8})
  }

  function sFeedChart(lt) {
    const F = DATA.feeding
    bg(T.butter, lt, tintFor(T.butter))
    rt("Bottles got bigger", 540, 380, 112, T.ink, lt, 0.05, {w: 800, maxW: 920, ls: -3})
    rt("Average bottle size, by week (ml)", 540, 455, 42, T.ink, lt, 0.2, {w: 500, font: B, a: 0.8, maxW: 920})
    const base = 1180
    const maxH = 520
    const {gap, bw, x0} = barGeometry(F.weekly.length)
    const mx = Math.max(...F.weekly) * 1.03
    F.weekly.forEach((v, i) => {
      const p = eo(seg(lt, 0.4 + i * 0.1, 0.7))
      const bx = x0 + i * (bw + gap)
      const h = (v / mx) * maxH * p
      rrect(bx, base - h, bw, h, [8, 8, 0, 0], i === F.weekly.length - 1 ? T.ink : T.accent)
      text(String(v), bx + bw / 2, base - h - 18, 34, T.ink, {w: 800, a: p})
      text(F.weeklyLabels[i], bx + bw / 2, base + 46, 30, T.ink, {w: 600, font: B, a: 0.7})
    })
    rt(`${F.from} → ${F.to} ml`, 540, 1385, 140, T.ink, lt, 2.2, {w: 800, ls: -3, maxW: 920})
    rt(`from ${F.fromOz} oz to ${F.toOz} oz per feed`, 540, 1455, 46, T.ink, lt, 2.5, {w: 500, font: B, a: 0.85})
  }

  function sFeedFun(lt) {
    const F = DATA.feeding
    bg(T.paper, lt, rgba(T.accent, 0.05))
    rt("Feeding, by the numbers", 540, 380, 96, T.ink, lt, 0.05, {w: 800, maxW: 920, ls: -3})
    F.rows.forEach(([v, l], i) => {
      const p = eo(seg(lt, 0.4 + i * 0.4, 0.6))
      const y = 560 + i * 235
      x.save()
      x.globalAlpha *= p
      x.translate((1 - p) * 160, 0)
      x.fillStyle = rgba(T.ink, 0.25)
      x.fillRect(90, y - 100, 900, 4)
      text(v, 90, y + 40, 140, T.ink, {w: 800, align: "left", ls: -3, maxW: 900})
      text(l, 94, y + 100, 44, T.ink, {w: 500, font: B, align: "left", maxW: 890})
      x.restore()
    })
  }

  // All the milk, as something else: a glass filling while the count climbs.
  function sMilk(lt) {
    const m = S.milkBath
    bg(T.dark, lt, tintFor(T.dark))
    rt("All that milk is", 540, 360, 96, "#ffffff", lt, 0.05, {w: 800, maxW: 920, ls: -3})
    const gx = 340
    const gw = 400
    const gtop = 500
    const gh = 600
    const fill = eo(seg(lt, 0.6, 2.6))
    // the glass
    x.save()
    x.beginPath()
    x.roundRect(gx, gtop, gw, gh, [10, 10, 60, 60])
    x.clip()
    x.fillStyle = "rgba(255,255,255,0.10)"
    x.fillRect(gx, gtop, gw, gh)
    const level = gtop + gh - gh * fill
    x.fillStyle = "#fdfdfb"
    x.beginPath()
    x.moveTo(gx, gtop + gh)
    for (let px = 0; px <= gw; px += 10) {
      x.lineTo(gx + px, level + Math.sin(px / 38 + lt * 5) * 9 * (fill < 1 ? 1 : 0.4))
    }
    x.lineTo(gx + gw, gtop + gh)
    x.closePath()
    x.fill()
    x.restore()
    x.strokeStyle = "rgba(255,255,255,0.65)"
    x.lineWidth = 8
    x.beginPath()
    x.roundRect(gx, gtop, gw, gh, [10, 10, 60, 60])
    x.stroke()
    // emoji floating up out of the glass
    for (let i = 0; i < 7; i++) {
      const d = 1.4 + i * 0.32
      const tt = lt - d
      if (tt < 0) continue
      const px = 200 + rand(i + 40) * 680 + Math.sin(tt * 2 + i) * 30
      const py = 1050 - tt * 190
      emoji(m.emoji, px, py, 70 + rand(i) * 30, {a: clamp(1.4 - tt * 0.45) * clamp(tt * 3), rot: Math.sin(tt * 2 + i) * 0.4})
    }
    const n = Math.round(counter(m.count, lt, 0.6, 2.6))
    num(commas(n), 540, 1330, 180, T.butter, {a: eo(seg(lt, 0.5, 0.4))})
    rt(m.unit, 540, 1410, 80, "#ffffff", lt, 1.0, {w: 800, maxW: 920, ls: -2})
    rt(`${m.liters} liters, if you are counting`, 540, 1480, 40, "#f1f4fa", lt, 3.2, {w: 500, font: B, a: 0.8})
  }

  // The day as a clock face: a sweeping hand reveals when the bottles happen.
  function sClock(lt) {
    const c = S.clock24
    bg(T.dark, lt, tintFor(T.dark))
    rt("The feeding clock", 540, 340, 100, "#ffffff", lt, 0.05, {w: 800, maxW: 920, ls: -3})
    const cx = 540
    const cy = 900
    const r0 = 150
    const rmax = 330
    const mx = Math.max(...c.hours)
    const sweep = eo(seg(lt, 0.5, 2.6))
    const ang = (h) => -Math.PI / 2 + ((h + 0.5) / 24) * Math.PI * 2
    x.save()
    x.strokeStyle = "rgba(255,255,255,0.18)"
    x.lineWidth = 3
    x.beginPath()
    x.arc(cx, cy, r0 - 14, 0, 7)
    x.stroke()
    x.restore()
    c.hours.forEach((v, h) => {
      const reveal = clamp(sweep * 24 - h + 0.5)
      if (reveal <= 0) return
      const len = (v / mx) * (rmax - r0) * eob(reveal) + 8
      const a = ang(h)
      const peak = v === mx
      x.save()
      x.strokeStyle = peak ? T.butter : rgba("#ffffff", 0.5)
      x.lineWidth = 30
      x.lineCap = "round"
      x.beginPath()
      x.moveTo(cx + Math.cos(a) * r0, cy + Math.sin(a) * r0)
      x.lineTo(cx + Math.cos(a) * (r0 + len), cy + Math.sin(a) * (r0 + len))
      x.stroke()
      x.restore()
    })
    // the hand
    if (sweep < 1) {
      const a = -Math.PI / 2 + sweep * Math.PI * 2
      x.save()
      x.strokeStyle = T.butter
      x.lineWidth = 6
      x.beginPath()
      x.moveTo(cx, cy)
      x.lineTo(cx + Math.cos(a) * (rmax + 30), cy + Math.sin(a) * (rmax + 30))
      x.stroke()
      x.restore()
    }
    ;[["12 AM", 0, -1], ["6 AM", 1, 0], ["12 PM", 0, 1], ["6 PM", -1, 0]].forEach(([l, dx, dy]) => {
      text(l, cx + dx * (rmax + 90), cy + dy * (rmax + 70) + 12, 32, "#ffffff", {w: 600, font: B, a: 0.6})
    })
    rt(c.peak, cx, cy + 14, 84, T.butter, lt, 3.0, {w: 800})
    rt("peak hour", cx, cy + 64, 34, "#ffffff", lt, 3.1, {w: 600, font: B, a: 0.75})
    rt(`${c.peakN} bottles at ${c.peak}`, 540, 1400, 54, "#ffffff", lt, 3.3, {w: 800, maxW: 920})
    rt(`${c.nightPct}% of bottles are after dark`, 540, 1470, 42, "#f1f4fa", lt, 3.6, {w: 500, font: B, a: 0.85, maxW: 920})
  }

  function sSleep(lt) {
    const s = S.sleepStretch
    bg(T.paper, lt, rgba(T.accent, 0.05))
    rt("The longest stretch", 540, 360, 104, T.ink, lt, 0.05, {w: 800, maxW: 920, ls: -3})
    rt("of sleep, by week (hours)", 540, 440, 42, T.ink, lt, 0.2, {w: 500, font: B, a: 0.8})
    const base = 1130
    const maxH = 480
    const {gap, bw, x0} = barGeometry(s.weekly.length)
    const mx = Math.max(...s.weekly) * 1.05
    s.weekly.forEach((v, i) => {
      const p = eo(seg(lt, 0.5 + i * 0.12, 0.7))
      const bx = x0 + i * (bw + gap)
      const h = (v / mx) * maxH * p
      rrect(bx, base - h, bw, h, [8, 8, 0, 0], i === s.weekly.length - 1 ? T.ink : T.accent)
      text(fixed(v, 1), bx + bw / 2, base - h - 18, 30, T.ink, {w: 800, a: p})
      text(s.weeklyLabels[i], bx + bw / 2, base + 46, 30, T.ink, {w: 600, font: B, a: 0.7})
    })
    emoji("😴", 880 + Math.sin(lt * 2) * 10, 560 - Math.abs(Math.sin(lt * 1.5)) * 30, 90, {scale: eob(seg(lt, 0.8, 0.6))})
    rt(`${s.from}h → ${s.to}h`, 540, 1340, 140, T.accent, lt, 2.2, {w: 800, ls: -3, maxW: 920})
    rt(`${s.totalDays} days asleep so far`, 540, 1420, 50, T.ink, lt, 2.6, {w: 700, font: B, maxW: 920})
    if (s.longestOn) rt(`Record: ${s.longest}, on ${s.longestOn}`, 540, 1490, 40, T.ink, lt, 3.0, {w: 500, font: B, a: 0.8, maxW: 920})
  }

  function sAwards(lt) {
    const list = S.awards.awards
    bg(T.dark, lt, tintFor(T.dark))
    rt(cap("awards", "And the awards go to…"), 540, 350, 92, "#ffffff", lt, 0.05, {w: 800, maxW: 920, ls: -3})
    list.forEach((aw, i) => {
      const d = 0.9 + i * 1.0
      const p = eob(seg(lt, d, 0.6))
      const y = 470 + i * 330
      x.save()
      x.globalAlpha *= clamp(p)
      x.translate((1 - p) * 300, 0)
      rrect(80, y, 920, 290, 36, "rgba(255,255,255,0.1)")
      x.fillStyle = T.butter
      x.beginPath()
      x.arc(220, y + 145, 92, 0, 7)
      x.fill()
      x.restore()
      emoji(aw.emoji, 220, y + 150, 100, {scale: p, rot: (1 - p) * 1.2})
      text(aw.title.toUpperCase(), 360, y + 80, 32, "#f1f4fa", {w: 700, font: B, ls: 3, align: "left", a: clamp(p) * 0.75, maxW: 600})
      text(aw.big, 360, y + 175, 100, T.butter, {w: 800, align: "left", a: clamp(p), maxW: 620, ls: -2})
      text(aw.caption, 360, y + 235, 40, "#ffffff", {w: 500, font: B, align: "left", a: clamp(p) * 0.85, maxW: 620})
      confetti(lt, d + 0.2, 24, 1.8)
    })
  }

  function sAge(lt) {
    const a = S.ageUnits
    bg(T.sky, lt, tintFor(T.sky))
    rt(cap("age", `${DATA.child} has been here for`), 540, 350, 76, T.ink, lt, 0.05, {w: 800, maxW: 920, ls: -2})
    ;[
      [a.days, "days", 0.5],
      [a.hours, "hours", 1.2],
      [a.minutes, "minutes", 1.9],
    ].forEach(([v, l, d], i) => {
      const y = 600 + i * 230
      const p = eo(seg(lt, d, 0.5))
      x.save()
      x.globalAlpha *= p
      num(commas(counter(v, lt, d, 1.2)), 540, y + 110, 170, T.accent)
      text(l, 540, y + 175, 50, T.ink, {w: 700, font: B, a: 0.85})
      x.restore()
    })
    rt(`${a.heartbeatsM} million heartbeats`, 540, 1340, 64, T.ink, lt, 2.9, {w: 800, maxW: 920, ls: -1})
    rt(`or ${commas(a.blueyEpisodes)} episodes of Bluey`, 540, 1420, 48, T.ink, lt, 3.3, {w: 600, font: B, a: 0.85, maxW: 920})
    emoji("🐶", 900 + Math.sin(lt * 4) * 8, 1560 - Math.abs(Math.sin(lt * 3)) * 50, 110, {scale: eob(seg(lt, 3.4, 0.5))})
  }


  // The newest achievements, as trophy cards that pop in one by one.
  function sTrophies(lt) {
    const t = S.trophies
    bg(T.dark, lt, tintFor(T.dark))
    rt(cap("trophies", "Achievement unlocked"), 540, 340, 88, "#ffffff", lt, 0.05, {w: 800, maxW: 920, ls: -3})
    // fewer than four cards sit lower, so the scene is not top-heavy
    const lift = (4 - t.items.length) * 100
    t.items.forEach((it, i) => {
      const d = 0.8 + i * 0.85
      const p = eob(seg(lt, d, 0.6))
      const y = 440 + lift + i * 250
      x.save()
      x.globalAlpha *= clamp(p)
      x.translate((1 - p) * 320, 0)
      rrect(80, y, 920, 220, 36, "rgba(255,255,255,0.1)")
      x.fillStyle = T.butter
      x.beginPath()
      x.arc(205, y + 110, 80, 0, 7)
      x.fill()
      // a shine that sweeps across once the card has landed
      const sh = seg(lt, d + 0.5, 0.7)
      if (sh > 0 && sh < 1) {
        x.save()
        x.beginPath()
        x.roundRect(80, y, 920, 220, 36)
        x.clip()
        x.fillStyle = "rgba(255,255,255,0.16)"
        x.translate(80 + sh * 1000, y)
        x.rotate(0.3)
        x.fillRect(-40, -100, 60, 420)
        x.restore()
      }
      x.restore()
      emoji(it.emoji, 205, y + 114 - Math.sin(clamp((lt - d) * 3, 0, Math.PI)) * 14, 92, {scale: p, rot: (1 - p) * 1.4})
      text(it.title, 320, y + 98, 46, "#ffffff", {w: 800, align: "left", a: clamp(p), maxW: 640, ls: -1})
      text(it.date, 320, y + 158, 36, T.butter, {w: 700, font: B, align: "left", a: clamp(p) * 0.9})
      confetti(lt, d + 0.2, 20, 1.6)
    })
    const foot = 440 + lift + t.items.length * 250 + 20
    if (t.more > 0) rt(`+${t.more} more unlocked`, 540, foot + 30, 44, "#ffffff", lt, 0.8 + t.items.length * 0.85, {w: 700, font: B, a: 0.85})
    rt(`${t.total} unlocked so far`, 540, foot + (t.more > 0 ? 95 : 35), 38, T.butter, lt, 1.0 + t.items.length * 0.85, {w: 600, font: B, a: 0.85})
  }

  // Last month and this month, side by side.
  function sCompare(lt) {
    const c = S.compare
    bg(T.paper, lt, rgba(T.accent, 0.05))
    rt(cap("compare", "This month vs last"), 540, 340, 90, T.ink, lt, 0.05, {w: 800, maxW: 920, ls: -3})
    c.rows.forEach((r, i) => {
      const d = 0.6 + i * 0.7
      const p = eo(seg(lt, d, 0.8))
      const y = 440 + i * 245
      const top = Math.max(r.lastValue, r.nowValue, 0.0001)
      text(r.label.toUpperCase(), 90, y + 20, 32, T.ink, {w: 700, font: B, ls: 3, align: "left", a: eo(seg(lt, d, 0.3)) * 0.7})
      const lw = (r.lastValue / top) * 560 * p
      const nw = (r.nowValue / top) * 560 * p
      rrect(90, y + 44, lw, 52, 14, rgba(T.ink, 0.22))
      rrect(90, y + 112, nw, 52, 14, T.accent)
      text(r.last, 90 + lw + 18, y + 84, 36, T.ink, {w: 700, align: "left", a: p * 0.65})
      text(r.now, 90 + nw + 18, y + 152, 42, T.ink, {w: 800, align: "left", a: p})
      text("last", 90, y + 190, 26, T.ink, {w: 600, font: B, align: "left", a: p * 0.45, ls: 1})
      const cp = eob(seg(lt, d + 0.7, 0.4))
      if (cp > 0) {
        const arrow = r.dir === "up" ? "▲" : r.dir === "down" ? "▼" : "＝"
        const col = r.dir === "up" ? T.accent : r.dir === "down" ? rgba(T.ink, 0.6) : rgba(T.ink, 0.5)
        x.save()
        x.translate(930, y + 105)
        x.scale(cp, cp)
        rrect(-80, -34, 160, 68, 34, col)
        x.restore()
        text(`${arrow} ${r.pct}%`, 930, y + 117, 36, "#ffffff", {w: 800, a: clamp(cp)})
      }
    })
    rt(c.headline, 540, 440 + c.rows.length * 245 + 40, 56, T.accent, lt, 0.6 + c.rows.length * 0.7 + 0.5, {w: 800, maxW: 920, ls: -1})
  }

  // The most-logged day: little emoji rain down and pile up while the count climbs.
  function sLogDay(lt) {
    const l = S.logDay
    bg(T.sky, lt, tintFor(T.sky))
    rt(cap("logDay", "The longest day"), 540, 340, 92, T.ink, lt, 0.05, {w: 800, maxW: 920, ls: -3})
    const glyphs = ["🍼", "🧷", "😴", "🧸", "💧", "🌙"]
    const n = Math.min(l.count, 48)
    const land = 1500
    for (let i = 0; i < n; i++) {
      const start = 0.5 + i * (2.4 / n)
      const u = lt - start
      if (u < 0) continue
      const col = i % 8
      const row = Math.floor(i / 8)
      const tx = 130 + col * 117 + (rand(i + 5) - 0.5) * 30
      const ty = land - row * 62 - rand(i + 9) * 16
      const fall = clamp(u / 0.55)
      const py = -100 + (ty + 100) * (fall * fall)
      const bounce = fall >= 1 ? Math.max(0, Math.sin((u - 0.55) * 12)) * 14 * Math.exp(-(u - 0.55) * 4) : 0
      emoji(glyphs[i % glyphs.length], tx, py - bounce, 74, {rot: (1 - fall) * (rand(i) - 0.5) * 3})
    }
    num(String(Math.round(counter(l.count, lt, 0.5, 2.4))), 540, 820, 330, T.accent, {a: eo(seg(lt, 0.4, 0.3))})
    rt("things logged in a day", 540, 910, 60, T.ink, lt, 1.0, {w: 800, maxW: 920, ls: -1})
    rt(l.day, 540, 985, 46, T.ink, lt, 2.6, {w: 600, font: B, a: 0.85})
    rt(`A usual day is about ${l.average}`, 540, 1050, 38, T.ink, lt, 3.0, {w: 500, font: B, a: 0.75, maxW: 920})
  }

  // The longest night with nothing to log, on a 6 PM to 8 AM timeline.
  function sQuietNight(lt) {
    const q = S.quietNight
    bg(T.dark, lt, tintFor(T.dark))
    for (let i = 0; i < 26; i++) {
      const tw = 0.4 + 0.6 * Math.abs(Math.sin(lt * 1.3 + i))
      x.fillStyle = `rgba(255,255,255,${0.25 * tw})`
      x.beginPath()
      x.arc(rand(i + 70) * W, 120 + rand(i + 71) * 900, 2 + rand(i + 72) * 3, 0, 7)
      x.fill()
    }
    rt(cap("quietNight", "The quietest night"), 540, 340, 92, "#ffffff", lt, 0.05, {w: 800, maxW: 920, ls: -3})
    const mp = eob(seg(lt, 0.4, 0.8))
    emoji("🌙", 540 + Math.sin(lt * 0.8) * 20, 640 + Math.sin(lt * 1.4) * 8, 260, {scale: mp, rot: Math.sin(lt) * 0.05})
    ;[0, 1, 2].forEach((k) => {
      const u = lt - 1.2 - k * 0.7
      if (u > 0) emoji("💤", 700 + k * 60 + Math.sin(u * 2 + k) * 14, 620 - (u % 2.4) * 90, 56 + k * 16, {a: clamp(1 - (u % 2.4) / 2.4)})
    })
    num(q.duration, 540, 1000, q.duration.length > 5 ? 190 : 230, T.butter, {a: eo(seg(lt, 0.8, 0.3))})
    rt("with nothing to log", 540, 1080, 52, "#ffffff", lt, 1.4, {w: 800, maxW: 920})
    // the timeline: 6 PM .. 8 AM
    const x0 = 100
    const w = 880
    const rel = (h) => (((h - 18) % 24) + 24) % 24
    rrect(x0, 1210, w, 26, 13, "rgba(255,255,255,0.15)")
    const a = clamp(rel(q.fromH) / 14)
    const b = clamp(rel(q.toH) / 14)
    const grow = eo(seg(lt, 1.8, 1.4))
    rrect(x0 + a * w, 1210, Math.max((b - a) * w * grow, 0), 26, 13, T.butter)
    ;[["6 PM", 0], ["12 AM", 6 / 14], ["8 AM", 1]].forEach(([l, f]) => text(l, x0 + f * w, 1285, 30, "#ffffff", {w: 600, font: B, a: 0.6}))
    rt(`${q.from} → ${q.to}`, 540, 1390, 56, T.butter, lt, 3.0, {w: 800, maxW: 920})
    rt(`the night of ${q.night}`, 540, 1455, 38, "#ffffff", lt, 3.3, {w: 500, font: B, a: 0.8})
  }

  // Whatever logged the most (a button, a voice assistant) gets a ring.
  function sHowWeLog(lt) {
    const h = S.howWeLog
    bg(T.butter, lt, tintFor(T.butter))
    rt(cap("howWeLog", "The supporting cast"), 540, 340, 92, T.ink, lt, 0.05, {w: 800, maxW: 920, ls: -3})
    const cx = 540
    const cy = 840
    const r = 250
    const p = eo(seg(lt, 0.6, 2.0))
    x.save()
    x.lineWidth = 70
    x.lineCap = "round"
    x.strokeStyle = rgba(T.ink, 0.14)
    x.beginPath()
    x.arc(cx, cy, r, 0, Math.PI * 2)
    x.stroke()
    x.strokeStyle = T.accent
    x.beginPath()
    x.arc(cx, cy, r, -Math.PI / 2, -Math.PI / 2 + (h.pct / 100) * Math.PI * 2 * p)
    x.stroke()
    x.restore()
    num(`${Math.round(h.pct * p)}%`, cx, cy + 50, 170, T.ink, {a: eo(seg(lt, 0.5, 0.3))})
    emoji("🔘", cx, cy - 120 + Math.sin(lt * 4) * 5, 90, {scale: eob(seg(lt, 0.9, 0.5))})
    rt(h.name, 540, 1230, 76, T.accent, lt, 1.6, {w: 800, maxW: 920, ls: -2})
    rt(`logged ${commas(h.count)} of the month's ${commas(h.total)} entries`, 540, 1310, 44, T.ink, lt, 2.0, {w: 600, font: B, a: 0.85, maxW: 920})
    rt("Every little bit helps", 540, 1390, 40, T.ink, lt, 2.6, {w: 500, font: B, a: 0.7})
  }

  function sOutro(lt) {
    bg(T.butter, lt, tintFor(T.butter))
    rt(DATA.outroOpener || "Happy", 540, 430, 170, T.ink, lt, 0.15, {w: 800, ls: -5, maxW: 920})
    rt(DATA.ageTitle + ",", 540, 640, 230, T.accent, lt, 0.3, {w: 800, ls: -7, maxW: 920})
    rt(DATA.child + ".", 540, 800, 160, T.ink, lt, 0.45, {w: 800, ls: -5, maxW: 920})
    ;(HOL ? [0, 1, 2, 3, 4].map(holEmoji) : ["🎉", "🍼", "🧸", "💤", "🎈"]).forEach((e, i) => {
      const p = eob(seg(lt, 0.9 + i * 0.18, 0.5))
      emoji(e, 140 + i * 200, 1230 - Math.abs(Math.sin(lt * 3 + i)) * 60 * p, 120, {scale: p})
    })
    rt(DATA.signoff || "See you next month", 540, 1480, 52, T.ink, lt, 2.2, {w: 700, font: B, a: 0.8})
    ribbon(lt, 1670, 1.2)
    confetti(lt, 0.2, 90, 3.6)
  }


  // ----------------------------------------------- the birthday edition
  function sYearIntro(lt) {
    const y = S.yearIntro
    bg(T.dark, lt, "rgba(255,255,255,0.05)")
    // a slow sunburst behind the numeral
    x.save()
    x.translate(540, 1000)
    x.rotate(lt * 0.12)
    for (let i = 0; i < 18; i++) {
      x.rotate((Math.PI * 2) / 18)
      x.fillStyle = rgba(T.butter, 0.09)
      x.beginPath()
      x.moveTo(0, 0)
      x.lineTo(1500, -90)
      x.lineTo(1500, 90)
      x.closePath()
      x.fill()
    }
    x.restore()
    rt(DATA.eyebrow, 540, 300, 34, T.butter, lt, 0.1, {w: 700, font: B, ls: 4, maxW: 940, a: 0.9})
    const p = eob(seg(lt, 0.5, 0.9))
    x.save()
    x.translate(540, 900)
    x.scale(p, p)
    x.rotate((1 - p) * -0.4)
    num(String(y.years), 0, 150, 900, T.butter)
    x.restore()
    rt(`${DATA.child} is ${y.word.toLowerCase()}!`, 540, 1330, 110, "#ffffff", lt, 1.4, {w: 800, maxW: 920, ls: -3})
    rt("The whole first year, wrapped.", 540, 1420, 50, T.butter, lt, 1.9, {w: 600, font: B, maxW: 920})
    for (let i = 0; i < 7; i++) {
      const ox = 80 + i * 150 + Math.sin(lt * 1.2 + i) * 30
      const oy = H - ((lt * (150 + rand(i) * 80) + rand(i + 50) * 900) % (H + 300)) + 200
      emoji("🎈", ox, oy, 130, {rot: Math.sin(lt + i) * 0.2})
    }
    confetti(lt, 0.4, 110, 3.6)
    ribbon(lt, 1600, 2.3)
  }

  // Full-screen number slams: one big figure per beat, the colors cutting.
  function sYearNumbers(lt) {
    const items = S.yearNumbers.items
    const beat = 1.5
    const idx = clamp(Math.floor((lt - 0.2) / beat), 0, items.length - 1)
    const u = Math.max(lt - 0.2 - idx * beat, 0)
    const [em, big, label] = items[idx]
    const palette = [T.accent, T.dark, T.butter, T.sky, T.accent, T.dark]
    const light = [false, false, true, true, false, false]
    const col = palette[idx % palette.length]
    const fg = light[idx % light.length] ? T.ink : "#ffffff"
    const hi = light[idx % light.length] ? T.accent : T.butter
    bg(col, u, light[idx % light.length] ? "rgba(255,255,255,0.28)" : "rgba(255,255,255,0.08)")
    const p = eob(seg(u, 0, 0.5))
    emoji(em, 540, 600 + Math.sin(u * 5) * 10, 240, {scale: p, rot: (1 - p) * 0.7})
    // Count the figure up, keeping its prefix ("+"), commas, decimals and unit.
    const parts = /^(\+?)([\d,]*\.?\d+)(.*)$/.exec(big)
    let shown = big
    if (parts) {
      const value = parseFloat(parts[2].replace(/,/g, ""))
      const dec = (parts[2].split(".")[1] || "").length
      const cur = value * eo(u / 0.9)
      shown = parts[1] + (dec ? fixed(cur, dec) : commas(cur)) + parts[3]
    }
    x.save()
    x.translate(540, 1000)
    x.scale(0.7 + 0.3 * p, 0.7 + 0.3 * p)
    text(shown, 0, 0, 280, hi, {w: 800, ls: -6, maxW: 940})
    x.restore()
    rt(label, 540, 1130, 78, fg, u, 0.25, {w: 800, maxW: 920, ls: -2})
    // beat dots
    items.forEach((_, i) => {
      x.fillStyle = i === idx ? hi : rgba(fg, 0.3)
      x.beginPath()
      x.arc(540 + (i - (items.length - 1) / 2) * 44, 1480, i === idx ? 12 : 8, 0, 7)
      x.fill()
    })
  }

  function sYearMonths(lt) {
    const y = S.yearMonths
    const cols = y.columns
    bg(T.paper, lt, rgba(T.accent, 0.05))
    rt("Month by month", 540, 350, 104, T.ink, lt, 0.05, {w: 800, maxW: 920, ls: -3})
    rt("diapers (bars) and weight (line)", 540, 425, 40, T.ink, lt, 0.2, {w: 500, font: B, a: 0.8})
    const base = 1180
    const maxH = 520
    const {gap, bw, x0} = barGeometry(cols.length)
    const mx = Math.max(...cols.filter((c) => c.diapers != null).map((c) => c.diapers)) * 1.05
    cols.forEach((c, i) => {
      if (c.diapers == null) return
      const p = eo(seg(lt, 0.5 + i * 0.14, 0.7))
      const bx = x0 + i * (bw + gap)
      const h = (c.diapers / mx) * maxH * p
      const hot = c.m === y.busiestMonth
      rrect(bx, base - h, bw, h, [8, 8, 0, 0], hot ? T.accent : rgba(T.accent, 0.45))
      text(String(c.m), bx + bw / 2, base + 46, 30, T.ink, {w: hot ? 800 : 600, font: B, a: hot ? 1 : 0.7})
    })
    // weight line over the bars, drawn as it goes
    const kgs = cols.filter((c) => c.kg != null).map((c) => c.kg)
    if (kgs.length >= 2) {
      const lo = Math.min(...kgs) - 0.3
      const hi = Math.max(...kgs) + 0.3
      const wy = (kg) => base - 40 - ((kg - lo) / (hi - lo)) * (maxH + 80)
      const reveal = eo(seg(lt, 1.0, 2.4)) * cols.length
      x.save()
      x.strokeStyle = T.ink
      x.lineWidth = 7
      x.lineJoin = "round"
      x.lineCap = "round"
      x.beginPath()
      let started = false
      cols.forEach((c, i) => {
        if (c.kg == null || i > reveal) return
        const px = x0 + i * (bw + gap) + bw / 2
        if (!started) {
          x.moveTo(px, wy(c.kg))
          started = true
        } else x.lineTo(px, wy(c.kg))
      })
      x.stroke()
      cols.forEach((c, i) => {
        if (c.kg == null || i > reveal) return
        const px = x0 + i * (bw + gap) + bw / 2
        x.fillStyle = T.paper
        x.beginPath()
        x.arc(px, wy(c.kg), 13, 0, 7)
        x.fill()
        x.fillStyle = T.ink
        x.beginPath()
        x.arc(px, wy(c.kg), 8, 0, 7)
        x.fill()
      })
      x.restore()
    }
    rt(`Month ${y.busiestMonth} was the busiest`, 540, 1330, 70, T.accent, lt, 3.4, {w: 800, maxW: 920, ls: -2})
    rt(`${commas(y.busiestCount)} diapers in 30 days`, 540, 1405, 46, T.ink, lt, 3.7, {w: 600, font: B, a: 0.85})
  }

  // How the first-year diaper guess moved, month by month, and where it landed.
  function sYearProjection(lt) {
    const pr = S.yearProjection
    bg(T.sky, lt, tintFor(T.sky))
    rt("Remember our first guess?", 540, 350, 96, T.ink, lt, 0.05, {w: 800, maxW: 920, ls: -3})
    rt("diapers in the first year, as predicted each month", 540, 425, 36, T.ink, lt, 0.2, {w: 500, font: B, a: 0.8, maxW: 920})
    const all = pr.points.map((p) => p[1]).concat([pr.actual])
    const lo = Math.min(...all) * 0.9
    const hi = Math.max(...all) * 1.08
    const cx0 = 160
    const cw = 790
    const top = 560
    const base = 1130
    const X = (m) => cx0 + ((m - 1) / 11) * cw
    const Y = (v) => base - ((v - lo) / (hi - lo)) * (base - top)
    x.fillStyle = rgba(T.ink, 0.15)
    x.fillRect(cx0 - 20, base, cw + 40, 3)
    const prog = eo(seg(lt, 0.6, 2.6)) * (pr.points.length - 1)
    const shown = []
    pr.points.forEach((p, i) => {
      if (i <= prog) shown.push([X(p[0]), Y(p[1]), p])
    })
    x.save()
    x.strokeStyle = T.accent
    x.lineWidth = 8
    x.lineJoin = "round"
    x.lineCap = "round"
    x.beginPath()
    shown.forEach(([px, py], i) => (i ? x.lineTo(px, py) : x.moveTo(px, py)))
    x.stroke()
    x.restore()
    shown.forEach(([px, py, p], i) => {
      x.fillStyle = T.sky
      x.beginPath()
      x.arc(px, py, 14, 0, 7)
      x.fill()
      x.fillStyle = T.accent
      x.beginPath()
      x.arc(px, py, 9, 0, 7)
      x.fill()
      if (i === 0) text(commas(p[1]), px + 14, py - 28, 38, T.ink, {w: 800, align: "left"})
    })
    for (let m = 1; m <= 12; m += 1) {
      if (m === 1 || m === 6 || m === 12) text(String(m), X(m), base + 50, 32, T.ink, {w: 600, font: B, a: 0.7})
    }
    // the real answer lands
    const ap = eob(seg(lt, 3.4, 0.7))
    if (ap > 0) {
      x.save()
      x.translate(X(12), Y(pr.actual))
      x.scale(ap, ap)
      emoji("🎯", 0, 0, 110)
      x.restore()
    }
    rt(`Month ${pr.firstMonth} guessed ${commas(pr.first)}.`, 540, 1290, 58, T.ink, lt, 3.2, {w: 700, maxW: 920})
    rt(`The real answer: ${commas(pr.actual)}`, 540, 1400, 92, T.accent, lt, 3.7, {w: 800, maxW: 920, ls: -3})
    if (pr.offPct > 0) rt(`off by just ${pr.offPct}%`, 540, 1470, 42, T.ink, lt, 4.2, {w: 600, font: B, a: 0.8})
    confetti(lt, 3.7, 40, 2.2)
  }

  function sYearGrowth(lt) {
    const g = S.yearGrowth
    bg(T.accent, lt, "rgba(255,255,255,0.09)")
    rt("SINCE DAY ONE", 540, 380, 38, "#ffffff", lt, 0.05, {w: 700, font: B, ls: 6, a: 0.8})
    const p = eo(seg(lt, 0.4, 1.8))
    num("×" + fixed(1 + (g.timesValue - 1) * p, 1), 540, 880, 420, T.butter, {a: eo(seg(lt, 0.2, 0.3))})
    rt("times the birth weight", 540, 1000, 76, "#ffffff", lt, 1.4, {w: 800, maxW: 920, ls: -2})
    // a little one and a bigger one
    const a = eob(seg(lt, 1.6, 0.6))
    const b = eob(seg(lt, 2.1, 0.7))
    emoji("👶", 300, 1250, 100, {scale: a})
    emoji("👶", 700, 1230 - (b > 0 ? Math.abs(Math.sin(lt * 3)) * 18 : 0), 100 + 150 * Math.min(g.timesValue / 4, 1), {scale: b})
    rt(`${g.startKg} kg → ${g.nowKg} kg`, 540, 1420, 66, "#ffffff", lt, 2.6, {w: 800, maxW: 920})
    if (g.doubled) chip(`Doubled on ${g.doubled}`, 520, 1500, T.butter, T.ink, eob(seg(lt, 3.0, 0.4)))
    if (g.tripled) chip(`Tripled on ${g.tripled}`, 960, 1500, "#ffffff", T.ink, eob(seg(lt, 3.4, 0.4)))
    confetti(lt, 3.4, 40, 2.0)
  }

  function sYearChapters(lt) {
    const cards = S.yearChapters.cards
    const beat = 0.62
    const idx = clamp(Math.floor((lt - 0.5) / beat), -1, cards.length - 1)
    const bgs = [T.butter, T.sky, T.paper]
    bg(bgs[Math.max(idx, 0) % 3], lt, rgba(T.accent, 0.07))
    rt("Twelve chapters", 540, 330, 92, T.ink, lt, 0.0, {w: 800, maxW: 920, ls: -3})
    if (idx >= 0) {
      const c = cards[idx]
      const u = lt - 0.5 - idx * beat
      const p = eo(u / 0.18)
      x.save()
      x.translate((1 - p) * 260, 0)
      x.globalAlpha *= clamp(p * 1.4)
      num(String(c.m), 540, 880, 430, T.accent)
      text(`MONTH ${c.m}`, 540, 560, 44, T.ink, {w: 700, font: B, ls: 6, a: 0.7})
      text(c.title, 540, 1010, 74, T.ink, {w: 800, maxW: 920, ls: -2})
      c.lines.forEach((l, i) => text(l, 540, 1100 + i * 66, 50, T.ink, {w: 600, font: B, a: 0.85}))
      x.restore()
    }
    cards.forEach((c, i) => {
      x.fillStyle = i <= idx ? T.accent : rgba(T.ink, 0.2)
      x.beginPath()
      x.arc(540 + (i - (cards.length - 1) / 2) * 56, 1440, i === idx ? 15 : 9, 0, 7)
      x.fill()
    })
  }

  function sYearOutro(lt) {
    bg(T.dark, lt, "rgba(255,255,255,0.05)")
    // fireworks: three bursts
    ;[[0.4, 280, 560], [1.3, 800, 470], [2.2, 540, 700]].forEach(([d, bx, by], k) => {
      const t = lt - d
      if (t < 0 || t > 1.6) return
      for (let i = 0; i < 26; i++) {
        const a = (i / 26) * Math.PI * 2
        const r = 30 + eo(t / 1.2) * (170 + rand(i + k * 9) * 90)
        x.strokeStyle = confettiColors[(i + k) % confettiColors.length]
        x.globalAlpha = clamp(1.6 - t) 
        x.lineWidth = 7
        x.lineCap = "round"
        x.beginPath()
        x.moveTo(bx + Math.cos(a) * (r - 38), by + Math.sin(a) * (r - 38))
        x.lineTo(bx + Math.cos(a) * r, by + Math.sin(a) * r)
        x.stroke()
      }
      x.globalAlpha = 1
    })
    const p = eob(seg(lt, 0.5, 0.8))
    emoji("🎂", 540, 960 + Math.sin(lt * 2.4) * 14, 420, {scale: p, rot: Math.sin(lt * 2) * 0.05})
    rt("Happy birthday,", 540, 1320, 110, T.butter, lt, 1.2, {w: 800, maxW: 920, ls: -3})
    rt(DATA.child + "!", 540, 1450, 150, "#ffffff", lt, 1.5, {w: 800, maxW: 920, ls: -4})
    rt("Here's to year " + (S.yearOutro.years + 1), 540, 1545, 46, T.butter, lt, 2.4, {w: 600, font: B, a: 0.9})
    ribbon(lt, 1700, 3.0)
    confetti(lt, 0.2, 150, 5.2)
  }

  // ----------------------------------------------------------- the timeline
  const defs = {
    intro: [LEN.intro, sIntro],
    diapers: [LEN.diapers, sDiapers],
    report: [1.7 + 1.3 * ((DATA.diapers && DATA.diapers.report) || {rows: []}).rows.length, sReport],
    shift: [LEN.shift, sShift],
    diaperTower: [LEN.diaperTower, sTower],
    busiestDay: [LEN.busiestDay, sBusiest],
    weightHero: [LEN.weightHero, sWeightHero],
    weightChart: [LEN.weightChart, sWeightChart],
    butter: [LEN.butter, sButter],
    feedHero: [LEN.feedHero, sFeedHero],
    feedChart: [LEN.feedChart, sFeedChart],
    feedFun: [LEN.feedFun, sFeedFun],
    milkBath: [LEN.milkBath, sMilk],
    clock24: [LEN.clock24, sClock],
    sleepStretch: [LEN.sleepStretch, sSleep],
    awards: [2.0 + 1.0 * ((S.awards && S.awards.awards) || []).length, sAwards],
    ageUnits: [LEN.ageUnits, sAge],
    trophies: [1.8 + 0.85 * ((S.trophies && S.trophies.items) || []).length + 1.2, sTrophies],
    compare: [1.4 + 0.7 * ((S.compare && S.compare.rows) || []).length + 1.8, sCompare],
    logDay: [LEN.logDay, sLogDay],
    quietNight: [LEN.quietNight, sQuietNight],
    howWeLog: [LEN.howWeLog, sHowWeLog],
    outro: [LEN.outro, sOutro],
    yearIntro: [LEN.yearIntro, sYearIntro],
    yearNumbers: [0.4 + 1.5 * ((S.yearNumbers && S.yearNumbers.items) || []).length, sYearNumbers],
    yearMonths: [LEN.yearMonths, sYearMonths],
    yearProjection: [LEN.yearProjection, sYearProjection],
    yearGrowth: [LEN.yearGrowth, sYearGrowth],
    yearChapters: [1.4 + 0.62 * ((S.yearChapters && S.yearChapters.cards) || []).length, sYearChapters],
    yearOutro: [LEN.yearOutro, sYearOutro],
  }
  const scenes = DATA.order.map((id) => defs[id]).filter(Boolean)
  const starts = scenes.reduce((a, s, i) => (a.push(i ? a[i - 1] + scenes[i - 1][0] : 0), a), [])
  const total = starts[starts.length - 1] + scenes[scenes.length - 1][0]

  // Four ways to get from one scene to the next; the month picks one.
  function transition(kind, i, lt) {
    const prev = scenes[i - 1]
    const cur = scenes[i]
    const p = eo(lt / TRANSITION)
    if (kind === "slide") {
      x.save()
      x.translate(-p * W, 0)
      prev[1](prev[0] + lt)
      x.restore()
      x.save()
      x.translate((1 - p) * W, 0)
      cur[1](lt)
      x.restore()
    } else if (kind === "split") {
      prev[1](prev[0] + lt)
      x.save()
      x.beginPath()
      const n = 8
      const h = (H + 600) / n
      for (let k = 0; k < n; k++) {
        const w = clamp(p * 1.5 - k * 0.07) * (W + 200)
        const y = -300 + k * h
        if (k % 2) x.rect(W + 100 - w, y, w, h + 1)
        else x.rect(-100, y, w, h + 1)
      }
      x.clip()
      cur[1](lt)
      x.restore()
    } else if (kind === "zoom") {
      cur[1](lt)
      x.save()
      x.globalAlpha = 1 - p
      x.translate(540, 1000)
      x.scale(1 + p * 0.5, 1 + p * 0.5)
      x.translate(-540, -1000)
      prev[1](prev[0] + lt)
      x.restore()
    } else {
      // circle wipe: the previous scene stays underneath while a circle opens.
      prev[1](prev[0] + lt)
      x.save()
      x.beginPath()
      x.arc(540, 1350, p * 2500, 0, 7)
      x.clip()
      cur[1](lt)
      x.restore()
    }
  }

  function draw(t) {
    t = clamp(t, 0, total - 0.001)
    let i = starts.length - 1
    while (starts[i] > t) i--
    const lt = t - starts[i]
    x.save()
    x.translate(0, 80)
    const kinds = ["circle", "slide", "split", "zoom"]
    const kind = DATA.transition === "mix" ? kinds[i % kinds.length] : DATA.transition || "circle"
    if (i > 0 && lt < TRANSITION) transition(kind, i, lt)
    else scenes[i][1](lt)
    ambient(t)
    x.restore()
  }

  // `chapters` (scene id + start + length) lets callers jump or label scenes.
  const chapters = DATA.order.filter((id) => defs[id]).map((id, i) => ({id, start: starts[i], length: scenes[i][0]}))
  return {total, draw, chapters, width: W, height: H}
}
