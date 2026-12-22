// Plays a monthly "wrapped" recap on a <canvas>.
//
//   <div id="..." phx-hook="WrappedPlayer" phx-update="ignore" class="group"
//        data-report="{...json...}" data-autoplay="true" data-filename="astrid-3-months">
//     <canvas data-wrapped-canvas width="1080" height="1920"></canvas>
//     <button data-wrapped-toggle>   play / pause
//     <button data-wrapped-restart>  replay from the start
//     <button data-wrapped-save>     record it and download a video file
//     <div data-wrapped-bar>         progress (its width is set here)
//     <p data-wrapped-note>          status / error text
//   </div>
//
// `data-state` on the root is idle | playing | paused | ended | recording, for
// CSS to react to. Nothing is fetched: the report is in the page, the video is
// drawn live, and "save" records that same drawing with MediaRecorder.
import {createWrapped} from "../wrapped/player"

// The Safari/Chrome-friendly formats first: mp4 plays everywhere people share.
const RECORD_TYPES = [
  "video/mp4;codecs=avc1.42E01E",
  "video/mp4",
  "video/webm;codecs=vp9",
  "video/webm;codecs=vp8",
  "video/webm",
]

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

    const font = getComputedStyle(document.documentElement).getPropertyValue("--font-sans").trim()
    this.video = createWrapped(this.canvas, data, {font: font || undefined})

    this.bind("[data-wrapped-toggle]", () => this.toggle())
    this.bind("[data-wrapped-restart]", () => this.restart())
    this.bind("[data-wrapped-save]", () => this.save())

    // The poster is the intro once its text has settled; autoplay unless the
    // person prefers reduced motion.
    this.poster = Math.min(2.2, this.video.total - 0.1)
    this.state("idle")
    const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches
    const ready = document.fonts && document.fonts.ready ? document.fonts.ready : Promise.resolve()

    ready.then(() => {
      if (this.gone) return
      this.video.draw(this.poster)
      if (this.el.dataset.autoplay === "true" && !reduced) this.play()
    })
  },

  destroyed() {
    this.gone = true
    this.stop()
    if (this.recorder && this.recorder.state !== "inactive") this.recorder.stop()
  },

  bind(selector, fn) {
    const el = this.el.querySelector(selector)
    if (el) el.addEventListener("click", fn)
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
  },

  finished() {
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
    const type = window.MediaRecorder && RECORD_TYPES.find((t) => MediaRecorder.isTypeSupported(t))
    if (!type || !this.canvas.captureStream) {
      return this.say("Saving a video isn't supported in this browser. Try Safari or Chrome.")
    }

    this.stop()
    const chunks = []
    const recorder = new MediaRecorder(this.canvas.captureStream(30), {
      mimeType: type,
      videoBitsPerSecond: 8_000_000,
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
