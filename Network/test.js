const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const testnet = require('hyperdht/testnet')
const { Peer, topic } = require('./peer')
const { publish, unpack } = require('./score')
const Library = require('./library')
const example = {
  video: 'test_Vid-01', title: 'Evening practice', author: 'Test', artist: 'Fixture',
  technique: 'Fingerpicking', level: 'Intermediate',
  score: { duration: 12, tuning: ['E','B','G','D','A','E'], capo: 2, delay: 0.05,
    sync: [[1, 1.1]], media: '/private/movie.mp4', key: 'secret', usage: { tokens: 300 },
    sections: [{ time: 0, name: 'Verse' }], tips: [{ time: 0, chord: 'C', headline: 'Thumb', body: 'Use the thumb.' }],
    events: [{ time: 1, bar: 1, duration: 1, attack: 'pluck', notes: [{ string: 3, fret: 2, tech: '', pick: 'i', finger: 2 }] }]
  }
}
function folder (t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'lesson-peer-'))
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }))
  return dir
}
async function wait (check) {
  for (let i = 0; i < 250; i++) {
    if (check()) return
    await new Promise(resolve => setTimeout(resolve, 60))
  }
  assert.fail('Timed out: ' + check.toString())
}

test('Only signed, bounded scores can enter the cache', t => {
  const dir = folder(t)
  const packet = publish(example, dir)
  const { score } = unpack(packet)
  for (const k of ['media','usage','key']) assert.equal(score[k], undefined)
  assert.equal(score.events[0].notes[0].finger, 2)
  assert.throws(() => unpack({ ...packet, body: packet.body.slice(4) }))
  assert.throws(() => unpack({ ...packet, head: { ...packet.head, title: 'Spoof' } }))
  assert.throws(() => publish({ ...example, video: 'invalid' }, dir))
  assert.throws(() => publish({ ...example, score: { ...example.score, sync: [[1,1],[2,0.4]] } }, dir))
  const db = new Library(dir)
  db.store(packet, 'cache', 10000, () => 0)
  const before = db.used
  const other = publish({ ...example, title: 'New' }, dir)
  db.store(other, 'cache', before + 16, id => id === packet.head.id ? 4 : 1)
  assert(!db.entries.has(packet.head.id) && db.entries.has(other.head.id))
  db.store(packet, 'published')
  db.makeRoom(0, () => 0)
  assert.equal(db.used, 0)
  assert(new Library(dir).entries.has(packet.head.id))
})

test('Three encrypted peers on an isolated loopback DHT', { timeout: 45000 }, async t => {
  const net = await testnet(5)
  const peers = []
  const dir = folder(t)
  t.after(async () => {
    await Promise.all(peers.map(p => p.closed ? null : p.close()))
    await net.destroy()
  })
  const start = (name, cache, messages = []) => {
    const p = new Peer(path.join(dir, name), msg => messages.push(msg), { dht: net.createNode({ firewalled: false }) })
    peers.push(p)
    p.start(cache)
    return p
  }
  const a = start('publisher', 0)
  await a.catalog.flushed()
  const b = start('volunteer', 50)
  await wait(() => b.peers.size > 0)
  a.publish(example)
  const id = [...a.library.entries.keys()][0]
  await wait(() => b.library.entries.has(id))
  assert.equal(b.library.read(id).head.key, a.library.read(id).head.key)
  await wait(() => a.copies(id) === 1)
  a.withdraw(id)
  a.limit(50)
  a.maintain()
  assert(!a.requests.has(id) && !a.library.entries.has(id))
  await a.close()
  await b.close()
  const replica = start('volunteer', 50)
  await replica.seeding.get(example.video).flushed()
  assert.notDeepEqual(topic(example.video), topic('test_Vid-02'))
  const messages = []
  const c = start('listener', 0, messages)
  await c.catalog.destroy()
  c.search(example.video)
  await wait(() => c.offers().has(id))
  c.request(id)
  await wait(() => messages.some(x => x.type === 'score'))
  const result = messages.find(x => x.type === 'score')
  assert.deepEqual(result.score.sync, [[1, 1.1]])
  assert.equal(result.score.events[0].notes[0].pick, 'i')
  assert.equal(c.library.used, 0)
  assert.equal(c.library.entries.size, 0)
  replica.limit(0)
  await wait(() => !c.offers().has(id))
})

test('The website packet has the original score and a valid v1 signature', () => {
  const packet = require('../Website/assets/edition.json')
  const portable = JSON.parse(fs.readFileSync(path.join(__dirname, '../Website/assets/first-light.glesson')))
  const { head, score } = unpack(packet)
  assert.equal(head.title, portable.title)
  assert.equal(head.artist, portable.artist)
  assert.deepEqual(JSON.parse(JSON.stringify(score)), portable.score)
  const spec = fs.readFileSync(path.join(__dirname, 'PROTOCOL.md'), 'utf8')
  for (const expected of [head.id, head.digest, topic(head.video).toString('hex')]) {
    assert.ok(spec.includes(expected))
  }
})


test('Local author blocks survive restart, evict cached scores and reject new offers', async t => {
  const dir = folder(t)
  const edition = publish(example, folder(t))
  const { key, id } = edition.head
  const receiver = new Peer(dir)
  receiver.closed = true // Test packet processing without opening a network.
  receiver.library.store(edition, 'cache', 100000, () => 0)
  const socket = {}
  receiver.peers.set(socket, new Map([[id, edition.head]]))
  receiver.requests.set(id, { socket, user: true })
  receiver.setBlocked(key, true)
  assert.equal(receiver.library.used, 0)
  assert(!receiver.requests.has(id) && !receiver.offers().has(id))
  const fresh = new Peer(dir)
  fresh.peers.set(socket, new Map())
  fresh.receive(socket, { offers: [edition.head] })
  assert(!fresh.offers().has(id))
  fresh.closed = true
  fresh.setBlocked(key, false)
  const restored = new Peer(dir)
  restored.peers.set(socket, new Map())
  restored.receive(socket, { offers: [edition.head] })
  assert(restored.offers().has(id))
  await fresh.close()
  await restored.close()
})
