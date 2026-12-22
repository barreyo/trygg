// A small generated soundtrack for the wrapped video: a music-box melody over
// a four-chord loop, a soft bass and a shaker, synthesized with the Web Audio
// API. No audio files. The melody is a pure function of a seed (the report's
// month and theme), so every month has its own tune and the same month always
// plays the same one.
//
// The player's clock is the source of truth: `play(now)` takes a function that
// returns the current video time in seconds, and a short look-ahead scheduler
// asks `notesBetween` for what falls in the next stretch. Pausing, replaying
// and recording all work off that same clock.
//
// Two outputs: the speakers (can be muted) and a MediaStream (always on), so
// "Save video" can record the same sound the person hears.

const MAJOR_PENTATONIC = [0, 2, 4, 7, 9]
const ROOTS = [57, 59, 60, 62, 64, 65] // A3 .. F4 as MIDI notes
// Chord roots, in semitones from the key: I, vi, IV, V.
const PROGRESSION = [0, -3, -7, -5]
const LOOKAHEAD = 1.2 // seconds scheduled ahead
const TICK_MS = 250

const rand = (i) => {
  const s = Math.sin(i * 127.1 + 311.7) * 43758.5453
  return s - Math.floor(s)
}
const mtof = (m) => 440 * Math.pow(2, (m - 69) / 12)
const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v))

export function createSoundtrack({seed = 1, total = 40} = {}) {
  const root = ROOTS[Math.floor(rand(seed * 3.1) * ROOTS.length)]
  const bpm = 92 + Math.floor(rand(seed * 5.7) * 24)
  const beat = 60 / bpm
  const step = beat / 2 // eighth notes
  const fade = (t) => clamp(t / 1.4) * clamp((total - t) / 1.6)

  // Every note that starts in [a, b): {t, dur, freq, gain, wave} or a noise tick.
  function notesBetween(a, b) {
    const out = []
    const first = Math.max(0, Math.floor(a / step))
    const last = Math.ceil(b / step)
    for (let n = first; n <= last; n++) {
      const t = n * step
      if (t < a || t >= b || t > total) continue
      const bar = Math.floor(n / 8)
      const inBar = n % 8
      const chord = PROGRESSION[bar % PROGRESSION.length]
      const g = fade(t)

      // melody: most eighth notes, a pentatonic pick that leans on chord tones
      const r = rand(seed * 1000 + n)
      if (inBar === 0 || r < 0.68) {
        const degree = MAJOR_PENTATONIC[Math.floor(rand(seed * 77 + n * 3) * 5)]
        const octave = rand(seed * 31 + n) < 0.3 ? 24 : 12
        out.push({t, dur: 0.55, freq: mtof(root + chord + degree + octave), gain: 0.085 * g, wave: "triangle"})
      }
      // bass on the first and third beat of the bar
      if (inBar === 0 || inBar === 4) {
        out.push({t, dur: beat * 1.8, freq: mtof(root + chord - 12), gain: 0.16 * g, wave: "sine"})
      }
      // a soft pad: the chord's triad at the top of each bar
      if (inBar === 0) {
        for (const iv of [0, 4, 7]) {
          out.push({t, dur: beat * 3.6, freq: mtof(root + chord + iv), gain: 0.03 * g, wave: "sine", slow: true})
        }
      }
      // shaker on the offbeats, once the tune has settled in
      if (t > beat * 4 && inBar % 2 === 1) out.push({t, dur: 0.06, noise: true, gain: 0.05 * g})
    }
    return out
  }

  let ctx = null
  let bus = null
  let speakers = null
  let streamNode = null
  let noise = null
  let session = null
  let timer = null
  let horizon = 0
  let muted = false

  function setup() {
    if (ctx) return true
    const Ctx = window.AudioContext || window.webkitAudioContext
    if (!Ctx) return false
    try {
      ctx = new Ctx()
    } catch (_e) {
      return false
    }
    bus = ctx.createGain()
    speakers = ctx.createGain()
    speakers.gain.value = muted ? 0 : 1
    bus.connect(speakers)
    speakers.connect(ctx.destination)
    if (ctx.createMediaStreamDestination) {
      streamNode = ctx.createMediaStreamDestination()
      bus.connect(streamNode)
    }
    // one second of white noise, reused for every shaker tick
    noise = ctx.createBuffer(1, ctx.sampleRate, ctx.sampleRate)
    const data = noise.getChannelData(0)
    for (let i = 0; i < data.length; i++) data[i] = Math.random() * 2 - 1
    return true
  }

  function voice(ev, when) {
    const dest = session
    if (ev.noise) {
      const src = ctx.createBufferSource()
      src.buffer = noise
      const hp = ctx.createBiquadFilter()
      hp.type = "highpass"
      hp.frequency.value = 6000
      const gain = ctx.createGain()
      gain.gain.setValueAtTime(ev.gain, when)
      gain.gain.exponentialRampToValueAtTime(0.0001, when + ev.dur)
      src.connect(hp).connect(gain).connect(dest)
      src.start(when, Math.random() * 0.5, ev.dur + 0.02)
      return
    }
    const osc = ctx.createOscillator()
    osc.type = ev.wave
    osc.frequency.value = ev.freq
    const gain = ctx.createGain()
    const peak = Math.max(ev.gain, 0.0002)
    gain.gain.setValueAtTime(0.0001, when)
    gain.gain.exponentialRampToValueAtTime(peak, when + (ev.slow ? 0.4 : 0.012))
    gain.gain.exponentialRampToValueAtTime(0.0001, when + ev.dur)
    osc.connect(gain).connect(dest)
    osc.start(when)
    osc.stop(when + ev.dur + 0.05)
  }

  function pump(now) {
    if (!ctx || ctx.state !== "running") {
      // not allowed to make noise yet (no tap so far): stay in step with the video
      horizon = now()
      return
    }
    const t0 = now()
    const from = Math.max(horizon, t0)
    const to = t0 + LOOKAHEAD
    for (const ev of notesBetween(from, to)) voice(ev, ctx.currentTime + (ev.t - t0))
    horizon = to
  }

  return {
    notesBetween,
    get supported() {
      return !!(window.AudioContext || window.webkitAudioContext)
    },
    // The MediaStream the recorder mixes in, or null.
    get stream() {
      return streamNode ? streamNode.stream : null
    },
    setMuted(m) {
      muted = !!m
      if (speakers) speakers.gain.value = muted ? 0 : 1
    },
    // Must be called from a click or tap the first time, or the browser keeps
    // the audio context asleep; it is harmless to call again.
    prepare() {
      if (!setup()) return false
      if (ctx.state === "suspended") ctx.resume().catch(() => {})
      return true
    },
    play(now) {
      if (!this.prepare()) return
      this.pause()
      session = ctx.createGain()
      session.connect(bus)
      horizon = now()
      pump(now)
      timer = setInterval(() => pump(now), TICK_MS)
    },
    pause() {
      if (timer) clearInterval(timer)
      timer = null
      if (session) {
        // let whatever is ringing die away instead of clicking off
        const s = session
        session = null
        try {
          s.gain.setTargetAtTime(0, ctx.currentTime, 0.05)
        } catch (_e) {
          /* context already closed */
        }
        setTimeout(() => s.disconnect(), 400)
      }
    },
    close() {
      this.pause()
      if (ctx) ctx.close().catch(() => {})
      ctx = null
    },
  }
}
