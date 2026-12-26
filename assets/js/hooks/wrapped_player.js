// Plays a monthly "wrapped" recap on a <canvas>.
//
//   <div id="..." phx-hook="WrappedPlayer" phx-update="ignore" class="group"
//        data-report="{...json...}" data-autoplay="true" data-filename="astrid-3-months">
//     <canvas data-wrapped-canvas width="1080" height="1920"></canvas>
//     <button data-wrapped-toggle>   play / pause
//     <button data-wrapped-restart>  replay from the start
//     <button data-wrapped-save>     record it and download a video file
//     <button data-wrapped-fullscreen>  enter / leave full screen (any number)
//     <div data-wrapped-box>         what goes full screen (the canvas and its overlays)
//     <div data-wrapped-bar>         progress (its width is set here)
//     <p data-wrapped-note>          status / error text
//   </div>
//
// A `wrapped:fullscreen` event on the root opens it full screen from the start
// (the Home card sends one when tapped). `data-state` on the root is idle |
// playing | paused | ended | recording and `data-fullscreen` is true | false, for
// CSS to react to. Nothing is fetched: the report is in the page, the video is
// drawn live, and "save" records that same drawing with MediaRecorder.
import {createWrapped} from "../wrapped/player"
import {createSoundtrack} from "../wrapped/soundtrack"

const SOUND_PREF = "trygg:wrapped-sound"

function readSoundPref() {
  try {
    return localStorage.getItem(SOUND_PREF) !== "off"
  } catch (_e) {
    return true
  }
}

function writeSoundPref(on) {
  try {
    localStorage.setItem(SOUND_PREF, on ? "on" : "off")
  } catch (_e) {
    /* private mode: the choice just lasts until the page closes */
  }
}

// The Safari/Chrome-friendly formats first: mp4 plays everywhere people share.
// With the soundtrack on the stream, ask for a container that carries audio.
const RECORD_TYPES_WITH_AUDIO = [
  "video/mp4;codecs=avc1.42E01E,mp4a.40.2",
  "video/mp4;codecs=avc1,mp4a.40.2",
  "video/webm;codecs=vp9,opus",
  "video/webm;codecs=vp8,opus",
]
const RECORD_TYPES = [
  "video/mp4;codecs=avc1.42E01E",
  "video/mp4",
  "video/webm;codecs=vp9",
  "video/webm;codecs=vp8",
  "video/webm",
]

function loadDisplayFont() {
  if (!document.fonts || !document.fonts.load) return Promise.resolve()
  const weights = [400, 600, 700, 800]
  return Promise.all(weights.map((w) => document.fonts.load(`${w} 64px "Bricolage Grotesque"`, "Aa1")))
    .catch(() => {})
    .then(() => document.fonts.ready)
}

const WrappedPlayer = {
  mounted() {
    this.canvas = this.el.querySelector("[data-wrapped-canvas]")
    this.bar = this.el.querySelector("[data-wrapped-bar]")
    this.note = this.el.querySelector("[data-wrapped-note]")
    this.raf = null
    this.t = 0
    this.last = 0
    this.recorder = null

    let data
    try {
      data = JSON.parse(this.el.dataset.report)
    } catch (_e) {
      return this.say("This recap can't be shown right now.")
    }

    const root = getComputedStyle(document.documentElement)
    const font = root.getPropertyValue("--font-sans").trim() || undefined
    this.video = createWrapped(this.canvas, data, {
      font,
      // Headlines in the self-hosted display face; the rest in the app font.
      display: `"Bricolage Grotesque", ${font || "system-ui, sans-serif"}`,
    })

    // A generated soundtrack, off on the Home card and when the viewer muted it.
    // Browsers keep audio asleep until a tap, so the first touch wakes it.
    this.sound = createSoundtrack({
      seed: (data.months || 1) + (data.theme || 0) * 13,
      total: this.video.total,
    })
    this.soundOn = this.el.dataset.sound !== "off" && readSoundPref()
    this.sound.setMuted(!this.soundOn)
    this.el.dataset.soundState = this.soundOn ? "on" : "off"
    this.el.addEventListener("pointerdown", () => this.sound.prepare(), {once: true})
    this.bind("[data-wrapped-sound]", () => this.toggleSound())

    // Full screen: the Fullscreen API where there is one, and a fixed, viewport
    // sized box (done in CSS off `data-fullscreen`) everywhere else, like iPhones.
    this.box = this.el.querySelector("[data-wrapped-box]") || this.canvas
    this.card = this.el.dataset.sound === "off"
    this.bind("[data-wrapped-fullscreen]", () => this.toggleFullscreen())
    this.el.addEventListener("wrapped:fullscreen", () => this.enterFullscreen({fromStart: true}))
    this.canvas.addEventListener("click", () => {
      if (this.isFullscreen()) this.toggle()
    })
    this.onFullscreenChange = () => {
      const native = document.fullscreenElement || document.webkitFullscreenElement
      // the person left with Esc or the system gesture
      if (this.isFullscreen() && this.native && native !== this.box) this.leaveFullscreen()
    }
    this.onKey = (e) => {
      if (e.key === "Escape" && this.isFullscreen()) this.leaveFullscreen()
    }
    document.addEventListener("fullscreenchange", this.onFullscreenChange)
    document.addEventListener("webkitfullscreenchange", this.onFullscreenChange)
    document.addEventListener("keydown", this.onKey)

    this.bind("[data-wrapped-toggle]", () => this.toggle())
    this.bind("[data-wrapped-restart]", () => this.restart())
    this.bind("[data-wrapped-save]", () => this.save())

    // The poster is the intro once its text has settled; autoplay unless the
    // person prefers reduced motion.
    this.poster = Math.min(2.2, this.video.total - 0.1)
    this.state("idle")
    const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches
    // Canvas text never triggers a font download by itself, so ask for the
    // weights the video uses and wait for them before the first frame.
    const ready = loadDisplayFont()

    ready.then(() => {
      if (this.gone) return
      this.video.draw(this.poster)
      if (this.el.dataset.autoplay === "true" && !reduced) this.play()
    })
  },

  destroyed() {
    this.gone = true
    if (this.isFullscreen()) this.leaveFullscreen()
    document.removeEventListener("fullscreenchange", this.onFullscreenChange)
    document.removeEventListener("webkitfullscreenchange", this.onFullscreenChange)
    document.removeEventListener("keydown", this.onKey)
    this.stop()
    if (this.sound) this.sound.close()
    if (this.recorder && this.recorder.state !== "inactive") this.recorder.stop()
  },

  bind(selector, fn) {
    this.el.querySelectorAll(selector).forEach((el) => el.addEventListener("click", fn))
  },

  isFullscreen() {
    return this.el.dataset.fullscreen === "true"
  },

  toggleFullscreen() {
    if (this.isFullscreen()) this.leaveFullscreen()
    else this.enterFullscreen({})
  },

  // Called from a tap, so audio may start. `fromStart` replays from the top (the
  // Home card's little loop becomes the full recap, with the sound the person
  // chose); from the player's own button it carries on where it is.
  enterFullscreen({fromStart}) {
    if (this.gone || this.isFullscreen() || this.el.dataset.state === "recording") return
    this.el.dataset.fullscreen = "true"
    document.documentElement.classList.add("wrapped-fullscreen")
    this.sound.prepare()

    if (this.card) {
      this.soundOn = readSoundPref()
      this.sound.setMuted(!this.soundOn)
      this.el.dataset.soundState = this.soundOn ? "on" : "off"
    }

    const request = this.box.requestFullscreen || this.box.webkitRequestFullscreen
    this.native = false
    if (request) {
      try {
        this.native = true
        Promise.resolve(request.call(this.box, {navigationUI: "hide"})).catch(() => {
          this.native = false // refused: the fixed-position fallback is already showing
        })
      } catch (_e) {
        this.native = false
      }
    }

    if (fromStart) {
      this.stop()
      this.t = 0
      this.play()
    } else if (this.el.dataset.state === "ended") {
      this.restart()
    }
  },

  leaveFullscreen() {
    if (!this.isFullscreen()) return
    this.el.dataset.fullscreen = "false"
    document.documentElement.classList.remove("wrapped-fullscreen")
    const native = document.fullscreenElement || document.webkitFullscreenElement
    if (native === this.box) {
      const exit = document.exitFullscreen || document.webkitExitFullscreen
      try {
        Promise.resolve(exit.call(document)).catch(() => {})
      } catch (_e) {
        /* already out */
      }
    }
    this.native = false
    // The Home card goes back to its silent little loop.
    if (this.card) {
      this.soundOn = false
      this.sound.setMuted(true)
      this.el.dataset.soundState = "off"
    }
  },

  state(s) {
    this.el.dataset.state = s
  },

  say(msg) {
    if (this.note) this.note.textContent = msg || ""
  },

  play() {
    if (this.t >= this.video.total - 0.05) this.t = 0
    this.last = performance.now()
    this.state("playing")
    this.say("")
    if (this.sound) this.sound.play(() => this.t)
    const tick = (now) => {
      this.t += (now - this.last) / 1000
      this.last = now
      if (this.t >= this.video.total) {
        this.t = this.video.total
        this.video.draw(this.video.total)
        this.progress()
        this.raf = null
        return this.finished()
      }
      this.video.draw(this.t)
      this.progress()
      this.raf = requestAnimationFrame(tick)
    }
    this.raf = requestAnimationFrame(tick)
  },

  stop() {
    if (this.raf) cancelAnimationFrame(this.raf)
    this.raf = null
    if (this.sound) this.sound.pause()
  },

  toggleSound() {
    this.soundOn = !this.soundOn
    this.sound.setMuted(!this.soundOn)
    this.el.dataset.soundState = this.soundOn ? "on" : "off"
    writeSoundPref(this.soundOn)
    // turning it on is a tap: the moment to wake the audio up
    if (this.soundOn) this.sound.prepare()
  },

  finished() {
    if (this.sound) this.sound.pause()
    if (this.recorder && this.recorder.state === "recording") {
      // Hold the last frame a beat so the recording does not cut off.
      setTimeout(() => this.recorder && this.recorder.stop(), 400)
    } else {
      this.state("ended")
    }
  },

  toggle() {
    if (this.el.dataset.state === "recording") return
    if (this.raf) {
      this.stop()
      this.state("paused")
    } else {
      this.play()
    }
  },

  restart() {
    if (this.el.dataset.state === "recording") return
    this.stop()
    this.t = 0
    this.play()
  },

  progress() {
    if (this.bar) this.bar.style.width = `${Math.min(100, (this.t / this.video.total) * 100)}%`
  },

  save() {
    if (this.el.dataset.state === "recording") return
    this.sound.prepare()
    const audio = this.sound.stream
    const types = audio ? [...RECORD_TYPES_WITH_AUDIO, ...RECORD_TYPES] : RECORD_TYPES
    const type = window.MediaRecorder && types.find((t) => MediaRecorder.isTypeSupported(t))
    if (!type || !this.canvas.captureStream) {
      return this.say("Saving a video isn't supported in this browser. Try Safari or Chrome.")
    }

    this.stop()
    const chunks = []
    const stream = this.canvas.captureStream(30)
    // the soundtrack goes into the recording whether or not it is muted here
    if (audio && /opus|mp4a/.test(type)) audio.getAudioTracks().forEach((track) => stream.addTrack(track))
    const recorder = new MediaRecorder(stream, {
      mimeType: type,
      videoBitsPerSecond: 8_000_000,
      audioBitsPerSecond: 128_000,
    })
    this.recorder = recorder
    recorder.ondataavailable = (e) => e.data && e.data.size && chunks.push(e.data)
    recorder.onstop = () => {
      this.recorder = null
      const ext = type.startsWith("video/mp4") ? "mp4" : "webm"
      const blob = new Blob(chunks, {type: type.split(";")[0]})
      const url = URL.createObjectURL(blob)
      const link = document.createElement("a")
      link.href = url
      link.download = `${this.el.dataset.filename || "wrapped"}.${ext}`
      document.body.appendChild(link)
      link.click()
      link.remove()
      setTimeout(() => URL.revokeObjectURL(url), 60_000)
      this.state("ended")
      this.say("Saved. Check your downloads.")
    }

    this.t = 0
    recorder.start(250)
    this.play()
    // `play` set the "playing" state and cleared the note; show recording instead.
    this.state("recording")
    this.say("Recording, it takes as long as the video. Keep this page open.")
  },
}

export default WrappedPlayer
