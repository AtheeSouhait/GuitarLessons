// Play the two local studies from the same files the Mac app imports.
const $ = selector => document.querySelector(selector)
const play = $('#play')
const repeat = $('#repeat')
const tempo = $('#tempo')
const cue = $('#cue')
let score, audio, bus, timer, nextTime, index = 0, playing = false, looping = false
let generation = 0, request = 0, bars = [], romance = false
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
  const active = event.notes
  $('#counter').textContent = 'Bar ' + event.bar + ' of ' + bars.length
  $('#shape').textContent = event.chord
  const tip = score.tips.filter(t => t.time <= event.time).at(-1).body
  if (cue.textContent !== tip) cue.textContent = tip
  document.querySelectorAll('.bars button').forEach((b, j) => b.setAttribute('aria-current', j === bar))
  const neck = $('#neck')
  neck.replaceChildren()
  neck.setAttribute('aria-label', event.chord + ', ' + active.map(n => 'string ' + n.string + ', fret ' + n.fret).join(' and '))
  const text = (x, y, value, fill) => svg('text', { x, y: y + 5, 'text-anchor': 'middle', fill, 'font-size': 16, 'font-weight': 600 }, value)
  const count = romance ? 12 : 4
  const step = 392 / count
  const x = f => f === 0 ? 34 : 53 + (f - 0.5) * step
  for (let f = 0; f <= count; f++) {
    const pos = 53 + f * step
    svg('line', { x1: pos, x2: pos, y1: 13, y2: 143, stroke: f ? '#788887' : '#fff5d3', 'stroke-width': f ? 1.5 : 4 })
    if (f) text(x(f), 167, f, '#b4c8c2')
  }
  for (const f of (romance ? [3,5,7,9,12] : [3])) {
    for (const cy of (f === 12 ? [52,104] : [78])) svg('circle', { cx: x(f), cy, r: 5, fill: '#ffffff30' })
  }
  // Keep all fretted notes down between picks, even on a string skipped in this bar.
  const shapes = { Am: '012200', C: '010230', G: '300023', Em: '000220' }
  const melody = romance ? score.events[i - (i - bars[bar]) % 3].notes.find(n => n.string === 1) : null
  score.tuning.forEach((name, s) => {
    const y = 13 + s * 26
    const now = active.find(n => n.string === s + 1)
    text(7, y, name, now ? '#ffbf64' : '#cbd8d3')
    svg('line', { x1: 20, x2: 445, y1: y, y2: y, stroke: now ? '#ffbf64' : '#a0afaa', 'stroke-width': 1 + s * 0.28 })
    const held = romance ? (s === 0 ? melody.fret : (s <= 2 && event.chord === 'Am' ? 5 : 0)) : Number(shapes[event.chord][s])
    const fret = now ? now.fret : held
    if (fret || now) {
      svg('circle', { cx: x(fret), cy: y, r: 12.5, fill: now ? '#ffbf64' : '#a4a3d6', stroke: '#172625', 'stroke-width': 2 })
      text(x(fret), y, fret, '#152221')
    }
  })
}

// Synthesize a pluck from decaying partials. No audio files or external requests.
function pluck (event, n, at) {
  const pitch = [64, 59, 55, 50, 45, 40][n.string - 1] + n.fret + score.capo
  const hz = 440 * 2 ** ((pitch - 69) / 12)
  const length = (romance && n.pick === 'p' ? 1.4 : event.duration) / Number(tempo.value)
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
      for (const note of event.notes) pluck(event, note, nextTime)
      setTimeout(() => { if (generation === id) draw(i) }, (nextTime - audio.currentTime) * 1000)
      const last = score.events[i+1]?.bar !== event.bar
      upcoming = looping && last ? bars[event.bar-1] : i+1
      nextTime += ((score.events[i + 1]?.time ?? (looping ? event.time + (romance ? 0.19 : 0.375) : score.duration)) - event.time) / Number(tempo.value)
    }
    timer = setTimeout(tick, 24)
  }
  tick()
}
play.onclick = async () => {
  if (playing) return stop()
  try {
    const id = generation
    audio ??= new AudioContext()
    await audio.resume()
    if (id !== generation || document.hidden || $('#cinema')?.open) return
    start()
    document.dispatchEvent(new Event('practice-started'))
  } catch {
    stop()
    cue.textContent = 'Sound is unavailable. Check your browser audio settings or download the study.'
  }
}
repeat.onclick = () => {
  looping = !looping
  repeat.setAttribute('aria-pressed', looping)
  if (playing && score.events[index+1]?.bar !== score.events[index].bar) start()
}
tempo.onchange = () => { if (playing) start() }
document.addEventListener('visibilitychange', () => { if (document.hidden) stop() })
async function loadPiece (key) {
  const turn = ++request
  stop()
  play.disabled = repeat.disabled = tempo.disabled = true
  index = 0
  looping = false
  repeat.setAttribute('aria-pressed', false)
  romance = key === 'spanish-romance'
  const title = romance ? 'Spanish Romance' : 'First Light'
  if ($('#piece-title')) {
    $('#piece-title').textContent = title
    $('#technique').textContent = romance ? 'Fingerpicking · Capo 2' : 'Fingerpicking · 80 bpm'
    $('#get-lesson').href = '/' + key + '.glesson'
    $('#get-lesson').textContent = 'Download the ' + title + ' lesson ↓'
    $('#romance-guide').hidden = !romance
    $('#light-guide').hidden = romance
    for (const b of document.querySelectorAll('[data-piece]')) b.setAttribute('aria-pressed', b.dataset.piece === key)
  }
  $('.bars').replaceChildren()
  $('#neck').replaceChildren()
  $('#shape').textContent = $('#counter').textContent = ''
  cue.textContent = 'Loading the lesson…'
  try {
    const response = await fetch('/' + key + '.glesson')
    if (!response.ok) throw new Error()
    const file = await response.json()
    if (turn !== request) return
    score = file.score
    bars = []
    score.events.forEach((event,i) => {
      if (score.events[i-1]?.bar === event.bar) return
      bars.push(i)
      const b = document.createElement('button')
      b.textContent = romance ? event.bar : event.chord
      b.setAttribute('aria-label', 'Bar ' + event.bar + ', ' + event.chord)
      b.onclick = () => { draw(i); if (playing) start() }
      $('.bars').append(b)
    })
    draw(0)
    play.disabled = repeat.disabled = tempo.disabled = false
  } catch {
    if (turn === request) cue.textContent = 'Select the piece to retry, or download the lesson below.'
  }
}
for (const b of document.querySelectorAll('[data-piece]')) b.onclick = () => loadPiece(b.dataset.piece)
loadPiece($('#cinema') ? 'spanish-romance' : 'first-light')
