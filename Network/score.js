// Wire format v1. Only these fields can enter a public lesson.
const { createHash, generateKeyPairSync, createPublicKey, sign, verify } = require('node:crypto')
const { gunzipSync } = require('node:zlib')
const { gzip } = require('pako')
// The Node binary can ship a different deflater from macOS zlib. Match the
// v1 signed fixture on every Mac, including its gzip OS field (Darwin).
function canonicalGzip (bytes) {
  const body = Buffer.from(gzip(bytes, { level: 6 }))
  body[9] = 19
  return body
}
const fs = require('node:fs')
const path = require('node:path')
const MAX_BODY = 4 * 1024 * 1024
const MAX_COMPRESSED = 1024 * 1024
const hash = b => createHash('sha256').update(b).digest('hex')
const video = id => typeof id === 'string' && /^[\w-]{11}$/.test(id)
function check (condition) {
  if (!condition) throw Error('Invalid lesson or unsupported format.')
}
function number (v, lo, hi, int = false) {
  check(Number.isFinite(v) && v >= lo && v <= hi && (!int || Number.isInteger(v)))
  return v
}
function text (s, max, required = false) {
  check(typeof s === 'string' && s.length <= max && (!required || s.trim()) &&
    !/[\x00-\x08\x0B-\x1F\x7F\u202a-\u202e\u2066-\u2069]/.test(s))
  return s
}
function list (a, max, map, min = 1) {
  check(Array.isArray(a) && a.length >= min && a.length <= max)
  return a.map(map)
}
function cleanScore (s) {
  const duration = number(s.duration, 0.75, 900)
  const tuning = list(s.tuning, 8, n => text(n, 16, true), 4)
  const timed = (a, max, map) => list(a, max, (entry, i) => {
    const time = number(entry.time, 0, duration + 0.49)
    check(!i || time >= a[i - 1].time)
    return { time, ...map(entry) }
  })
  const events = timed(s.events, 16000, e => {
    const notes = list(e.notes, tuning.length, n => ({
      string: number(n.string, 1, tuning.length, true), fret: number(n.fret, 0, 36, true),
      tech: text(n.tech, 24),
      finger: n.finger == null ? undefined : number(n.finger, 0, 5, true),
      pick: n.pick == null ? undefined : text(n.pick, 8)
    }))
    check(new Set(notes.map(n => n.string)).size === notes.length)
    return {
      duration: number(e.duration, 0.000001, 901), bar: number(e.bar, 0, 100000, true),
      chord: text(e.chord ?? '', 80), notes,
      attack: e.attack == null ? undefined : text(e.attack, 24),
      evidence: e.evidence == null ? undefined : text(e.evidence, 24)
    }
  })
  const sections = timed(s.sections, 512, m => ({ name: text(m.name, 160) }))
  const tips = timed(s.tips, 2048, t => ({
    headline: text(t.headline, 180), body: text(t.body, 4096), chord: text(t.chord, 80)
  }))
  const sync = list(s.sync ?? [], 1024, (pair, i) => {
    check(Array.isArray(pair) && pair.length === 2)
    return pair.map((v, axis) => {
      check(v > (i ? s.sync[i - 1][axis] : 0) && v < duration)
      return number(v, 0, duration)
    })
  }, 0)
  return { duration, tuning, capo: number(s.capo ?? 0, 0, 36, true), events, sections, tips,
    sync, delay: number(s.delay ?? 0, -900, 900) }
}
function identity (directory) {
  const file = path.join(directory, 'author.pem')
  if (!fs.existsSync(file)) {
    const { privateKey } = generateKeyPairSync('ed25519')
    fs.writeFileSync(file, privateKey.export({ type: 'pkcs8', format: 'pem' }), { mode: 0o600, flag: 'wx' })
  }
  return fs.readFileSync(file)
}
function metadata (m) {
  check(m.v === 1 && video(m.video) && ['Beginner', 'Intermediate', 'Advanced'].includes(m.level))
  return {
    v: 1, video: m.video, title: text(m.title, 240, true), artist: text(m.artist, 160),
    author: text(m.author, 64, true), level: m.level, technique: text(m.technique, 100, true),
    duration: number(m.duration, 0.75, 900), size: number(m.size, 1, MAX_COMPRESSED, true),
    digest: text(m.digest, 64), key: text(m.key, 64)
  }
}
function signedBytes (m) {
  return Buffer.from('guitar-lessons/v1\n' + JSON.stringify(m))
}
function publish (input, directory) {
  const score = cleanScore(input.score)
  const raw = Buffer.from(JSON.stringify(score))
  check(raw.length <= MAX_BODY)
  const body = canonicalGzip(raw)
  const key = identity(directory)
  const m = metadata({ ...input, v: 1, duration: score.duration, size: body.length, digest: hash(body),
    key: createPublicKey(key).export({ format: 'jwk' }).x })
  const bytes = signedBytes(m)
  const head = { ...m, id: hash(bytes), signature: sign(null, bytes, key).toString('base64') }
  return { head, body: body.toString('base64') }
}
function verifyHead (head) {
  const m = metadata(head)
  const bytes = signedBytes(m)
  const signature = text(head.signature, 88)
  check(/^[a-f0-9]{64}$/.test(m.digest) && head.id === hash(bytes) && /^[\w-]{43}$/.test(m.key))
  const key = createPublicKey({ format: 'jwk', key: { kty: 'OKP', crv: 'Ed25519', x: m.key } })
  check(verify(null, bytes, key, Buffer.from(signature, 'base64')))
  return { ...m, id: head.id, signature }
}
function unpack (packet) {
  const head = verifyHead(packet.head)
  const body = Buffer.from(text(packet.body, 1400000), 'base64')
  check(body.length === head.size && hash(body) === head.digest)
  const raw = gunzipSync(body, { maxOutputLength: MAX_BODY })
  const score = cleanScore(JSON.parse(raw))
  check(head.duration === score.duration && Buffer.from(JSON.stringify(score)).equals(raw))
  // Only forward a canonical gzip stream. Reject hidden fields or trailing bytes.
  check(canonicalGzip(raw).equals(body))
  return { head, score }
}
module.exports = { hash, publish, unpack, verifyHead, video, check }
