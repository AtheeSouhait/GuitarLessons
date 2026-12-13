// This player is for the bundled First Light study (eight eighth notes per bar).
const $ = selector => document.querySelector(selector)
const play = $('#play')
const repeat = $('#repeat')
const tempo = $('#tempo')
const cue = $('#cue')
let score, audio, bus, timer, nextTime, index = 0, playing = false, looping = false
let generation = 0
const svg = (type, attrs, text) => {
  const el = document.createElementNS('http://www.w3.org/2000/svg', type)
  for (const [k, v] of Object.entries(attrs)) el.setAttribute(k, v)
  if (text !== undefined) el.textContent = text
  $('#neck').append(el)
}
function draw (i) {
  index = i
  const event = score.events[i]
  const bar = event.bar - 1
  const active = event.notes[0]
  $('#counter').textContent = 'Bar ' + event.bar + ' of 8'
  $('#shape').textContent = event.chord
  const tip = score.tips[bar].body
  if (cue.textContent !== tip) cue.textContent = tip
  document.querySelectorAll('.bars button').forEach((b, j) => b.setAttribute('aria-current', j === bar))
  const neck = $('#neck')
  neck.replaceChildren()
  neck.setAttribute('aria-label', event.chord + ', string ' + active.string + ', fret ' + active.fret)
  const text = (x, y, value, fill) => svg('text', { x, y: y + 5, 'text-anchor': 'middle', fill, 'font-size': 16, 'font-weight': 600 }, value)
  const x = f => f === 0 ? 34 : 53 + (f - 0.5) * 98
  for (let f = 0; f <= 4; f++) {
    const pos = 53 + f * 98
    svg('line', { x1: pos, x2: pos, y1: 13, y2: 143, stroke: f ? '#788887' : '#fff5d3', 'stroke-width': f ? 1.5 : 4 })
    if (f) text(x(f), 167, f, '#b4c8c2')
  }
  svg('circle', { cx: x(3), cy: 78, r: 6, fill: '#ffffff30' })
  // Keep all fretted notes down between picks, even on a string skipped in this bar.
  const shapes = { Am: '012200', C: '010230', G: '300023', Em: '000220' }
  score.tuning.forEach((name, s) => {
    const y = 13 + s * 26
    const now = active.string === s + 1
    text(7, y, name, now ? '#ffbf64' : '#cbd8d3')
    svg('line', { x1: 20, x2: 445, y1: y, y2: y, stroke: now ? '#ffbf64' : '#a0afaa', 'stroke-width': 1 + s * 0.28 })
    const fret = now ? active.fret : Number(shapes[event.chord][s])
    if (fret || now) {
      svg('circle', { cx: x(fret), cy: y, r: 12.5, fill: now ? '#ffbf64' : '#a4a3d6', stroke: '#172625', 'stroke-width': 2 })
      text(x(fret), y, fret, '#152221')
    }
  })
}

// Synthesize a pluck from decaying partials. No audio files or external requests.
function pluck (event, at) {
  const n = event.notes[0]
  const pitch = [64, 59, 55, 50, 45, 40][n.string - 1] + n.fret
  const hz = 440 * 2 ** ((pitch - 69) / 12)
  const length = event.duration / Number(tempo.value)
  for (const [h, strength] of [1, 0.63, 0.32, 0.11, 0.04, 0.065, 0.06, 0.032].entries()) {
    const osc = audio.createOscillator()
    const env = audio.createGain()
    const peak = strength * (n.pick === 'p' ? 0.15 : 0.115)
    osc.frequency.value = hz * (h + 1) * (1 + 0.00005 * h * h)
    env.gain.setValueAtTime(0, at)
    env.gain.linearRampToValueAtTime(peak, at + 0.004)
    env.gain.exponentialRampToValueAtTime(0.00005, at + Math.min(length, 1.9 / (1 + h * 0.65)))
    osc.connect(env).connect(bus)
    osc.start(at)
    osc.stop(at + length + 0.01)
  }
}
function stop () {
  generation++
  clearTimeout(timer)
  playing = false
  if (bus) {
    bus.gain.setTargetAtTime(0, audio.currentTime, 0.008)
    const previous = bus
    setTimeout(() => previous.disconnect(), 100)
    bus = null
  }
  $('#play span').textContent = 'Play study'
  $('#play path').setAttribute('d', 'M4 2L18 10 4 18Z')
}
function start () {
  stop()
  const id = generation
  playing = true
  bus = audio.createGain()
  bus.connect(audio.destination)
  $('#play span').textContent = 'Pause'
  $('#play path').setAttribute('d', 'M4 2H8V18H4Z M12 2H16V18H12Z')
  nextTime = audio.currentTime + 0.02
  let upcoming = index
  function tick () {
    if (id !== generation) return
    if (audio.currentTime + 0.08 >= nextTime) {
      const i = upcoming
      if (i === score.events.length) {
        timer = setTimeout(() => { stop(); draw(0) }, Math.max(0, nextTime - audio.currentTime) * 1000)
        return
      }
      const event = score.events[i]
      nextTime = Math.max(nextTime, audio.currentTime)
      pluck(event, nextTime)
      setTimeout(() => { if (generation === id) draw(i) }, (nextTime - audio.currentTime) * 1000)
      upcoming = looping && i % 8 === 7 ? i - 7 : i + 1
      nextTime += ((score.events[i + 1]?.time ?? (looping ? event.time + 0.375 : score.duration)) - event.time) / Number(tempo.value)
    }
    timer = setTimeout(tick, 24)
  }
  tick()
}
play.onclick = async () => {
  if (playing) return stop()
  try {
    audio ??= new AudioContext()
    await audio.resume()
    start()
  } catch {
    stop()
    cue.textContent = 'Sound is unavailable. Check your browser audio settings or download the study.'
  }
}
repeat.onclick = () => {
  looping = !looping
  repeat.setAttribute('aria-pressed', looping)
  if (playing && index % 8 === 7) start()
}
tempo.onchange = () => { if (playing) start() }
document.addEventListener('visibilitychange', () => { if (document.hidden) stop() })
fetch('/first-light.glesson').then(r => r.json()).then(file => {
  score = file.score
  score.tips.forEach((tip, i) => {
    const button = document.createElement('button')
    button.textContent = tip.chord
    button.setAttribute('aria-label', 'Bar ' + (i + 1) + ', ' + tip.chord)
    button.onclick = () => { draw(i * 8); if (playing) start() }
    $('.bars').append(button)
  })
  draw(0)
  play.disabled = false
}).catch(() => {
  cue.textContent = 'Could not load the lesson. Reload the page to try again.'
  repeat.disabled = tempo.disabled = true
})
