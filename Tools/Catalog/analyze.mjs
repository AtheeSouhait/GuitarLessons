// Local parser for user-selected Guitar Pro folders.
import { importer, Settings } from '@coderline/alphatab'
import { readFileSync } from 'node:fs'
import { createInterface } from 'node:readline'

const settings = new Settings()
console.log = console.warn = console.error = () => {}
const count = (map,x) => map.set(x,(map.get(x) ?? 0)+1)
const top = (map,n,min=1) => [...map].filter(([,v])=>v>=min).sort((a,b)=>b[1]-a[1]).slice(0,n).map(([k])=>k)
function analyze(track) {
  let chosen = null
  const meta = {name: track.name || '', percussion: track.staves.some(s=>s.isPercussion),
                program: track.playbackInfo.program, notes: 0}
  for (const s of track.staves) {
    const frets=new Map(), chords=new Map(), shapes=new Map(), orders=new Map()
    let singles=0, attacks=0
    for (const bar of s.bars) {
      const groups = new Map()
      for (const v of bar.voices) for (const b of v.beats) {
        if (b.chord?.name && /^[A-G][a-gA-G0-9mb#()+/susadjniM-]{0,12}$/.test(b.chord.name)) count(chords,b.chord.name)
        for (const note of b.notes) {
          meta.notes++
          if (note.isTieDestination || note.isDead || note.string<1 || note.string>6 || note.fret<0 || note.fret>25) continue
          if (!groups.has(b.playbackStart)) groups.set(b.playbackStart,new Map())
          // alphaTab numbers strings from the bass. Lesson string 1 is the treble.
          groups.get(b.playbackStart).set(7-note.string,note.fret)
          if (note.fret) count(frets,note.fret)
        }
      }
      const order=[]
      for (const [,notes] of [...groups].sort((a,b)=>a[0]-b[0])) {
        attacks++
        if(notes.size===1){singles++;order.push(notes.keys().next().value)}
        if(notes.size>=3) count(shapes,[6,5,4,3,2,1].map(i=>notes.get(i)??'x').join('-'))
      }
      if(order.length===groups.size && order.length>=4 && new Set(order).size>=3) count(orders,order.slice(0,8).join(''))
    }
    if(s.isPercussion || s.tuning.length!==6 || !attacks || (chosen && chosen.attacks>=attacks)) continue
    chosen={tuning:Array.from(s.tuning),capo:s.capo,attacks,singles,frets:top(frets,5),
            chords:top(chords,8),shapes:top(shapes,3,2),order:top(orders,1,2)[0]}
  }
  return Object.assign(meta,chosen)
}
for await (const line of createInterface({input:process.stdin})) {
  const [id,file]=JSON.parse(line)
  let result
  try {
    const score=importer.ScoreLoader.loadScoreFromBytes(readFileSync(file),settings)
    result={title:score.title,artist:score.artist,tempo:score.tempo,tracks:score.tracks.map(analyze)}
  } catch { result={tracks:[]} }
  process.stdout.write(JSON.stringify([id,result])+'\n')
}
