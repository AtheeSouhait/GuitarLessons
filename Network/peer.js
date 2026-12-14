const fs = require('node:fs')
const path = require('node:path')
const Hyperswarm = require('hyperswarm')
const { hash, publish, unpack, verifyHead, video, check } = require('./score')
const Library = require('./library')
const topic = id => Buffer.from(hash('guitar-lessons/v1/' + (id ? 'youtube/' + id : 'catalog')), 'hex')
const MAX_LINE = 1500000
const MAX_ENTRIES = 2048
const notify = () => {}

class Peer {
  constructor (root, emit = notify, options = {}) {
    this.library = new Library(root)
    this.emit = emit
    this.options = options
    this.peers = new Map()
    this.seeding = new Map()
    this.blockFile = path.join(root, 'withdrawn.json')
    this.withdrawn = new Set(fs.existsSync(this.blockFile) ? JSON.parse(fs.readFileSync(this.blockFile)) : [])
    this.mutedFile = path.join(root, 'blocked-authors.json')
    this.blocked = new Set(fs.existsSync(this.mutedFile) ? JSON.parse(fs.readFileSync(this.mutedFile)) : [])
    for (const [id, entry] of this.library.entries) {
      if (entry.kind === 'cache' && this.blocked.has(entry.head.key)) this.library.remove(id, 'cache')
    }
    this.advertised = new Set()
    this.requests = new Map()
    this.cooldown = new Map()
    this.budget = 0
    this.query = ''
    this.copies = id => {
      let n = 0
      for (const remote of this.peers.values()) if (remote.has(id)) n++
      return n
    }
  }

  start (mb) {
    check(!this.swarm)
    this.swarm = new Hyperswarm({ maxPeers: 24, ...this.options })
    this.swarm.on('connection', socket => this.connect(socket))
    this.catalog = this.swarm.join(topic(), { limit: 12 })
    this.timer = setInterval(() => this.maintain(), 1000)
    this.advertised = new Set(this.library.entries.keys())
    this.limit(mb)
    if (this.library.damaged) this.error('A damaged publication was skipped.')
  }

  error (message) { this.emit({ type: 'error', message }) }

  limit (mb) {
    check(Number.isInteger(mb) && mb >= 0 && mb <= 1000)
    this.budget = mb * 1000000
    this.library.makeRoom(this.budget, this.copies)
    this.changed()
  }

  send (socket, message) {
    if (socket.destroyed || socket.writableLength > 4 * MAX_LINE) return socket.destroy()
    socket.write(Buffer.from(JSON.stringify(message) + '\n'))
  }

  advertise (socket, id = '') {
    const heads = []
    for (const { head } of this.library.entries.values()) {
      if (!id || topic(head.video).toString('hex') === id) heads.push(head)
      if (heads.length >= MAX_ENTRIES) break
    }
    if (!id) this.send(socket, { reset: 1 })
    for (let i = 0; i < heads.length; i += 32) this.send(socket, { offers: heads.slice(i, i + 32) })
  }

  connect (socket) {
    socket.on('error', notify)
    if (this.closed || this.peers.size >= 24) return socket.destroy()
    this.peers.set(socket, new Map())
    let buffer = Buffer.alloc(0)
    let since = Date.now()
    let received = 0
    let sent = 0
    let messages = 0
    socket.on('data', chunk => {
      try {
        if (Date.now() - since >= 60000) {
          since = Date.now()
          received = sent = messages = 0
        }
        received += chunk.length
        check(received <= 24000000)
        buffer = Buffer.concat([buffer, chunk])
        for (let end; (end = buffer.indexOf(10)) >= 0;) {
          check(end < MAX_LINE && ++messages <= 500)
          const msg = JSON.parse(buffer.subarray(0, end))
          buffer = buffer.subarray(end + 1)
          if (msg.get) check(++sent <= 120)
          this.receive(socket, msg)
        }
        check(buffer.length <= MAX_LINE)
      } catch { socket.destroy() }
    })
    socket.on('close', () => {
      this.peers.delete(socket)
      for (const r of this.requests.values()) if (r.socket === socket) r.until = 0
      this.refresh()
    })
    this.advertise(socket)
    if (this.query) this.send(socket, { find: topic(this.query).toString('hex') })
    this.refresh()
  }

  receive (socket, msg) {
    const remote = this.peers.get(socket)
    check(remote && !this.closed)
    if (msg.reset === 1) {
      remote.clear()
    } else if (Array.isArray(msg.removed)) {
      check(msg.removed.length <= MAX_ENTRIES)
      for (const id of msg.removed) remote.delete(id)
    } else if (Array.isArray(msg.offers)) {
      check(msg.offers.length <= 32)
      for (const h of msg.offers) {
        if (remote.size >= MAX_ENTRIES && h.video !== this.query) continue
        if (remote.size >= MAX_ENTRIES + 64) break
        const head = verifyHead(h)
        if (!this.blocked.has(head.key)) remote.set(head.id, head)
      }
    } else if (msg.find) {
      check(typeof msg.find === 'string' && /^[a-f0-9]{64}$/.test(msg.find))
      this.advertise(socket, msg.find)
      return
    } else if (msg.get) {
      if (this.library.entries.has(msg.get)) {
        const { head, body } = this.library.read(msg.get)
        this.send(socket, { head, body })
      }
      return
    } else if (msg.head) {
      const id = msg.head.id
      const r = this.requests.get(id)
      if (!r || r.socket !== socket) return
      const { head, score } = unpack(msg)
      this.requests.delete(id)
      if (this.blocked.has(head.key)) return
      if (r.user) this.emit({ type: 'score', head, score })
      if (this.budget && !this.withdrawn.has(id) && this.library.store(msg, 'cache', this.budget, this.copies)) {
        this.changed()
      } else {
        this.cooldown.set(id, Date.now() + 60000)
      }
      return
    } else throw Error('Unknown message')
    this.refresh()
  }

  changed () {
    if (this.closed) return
    const wanted = new Set([...this.library.entries.values()].map(e => e.head.video))
    for (const [id, session] of this.seeding) {
      if (wanted.has(id)) continue
      session.destroy().catch(notify)
      this.seeding.delete(id)
    }
    this.wanted = wanted
    this.announce()
    clearTimeout(this.broadcast)
    this.broadcast = setTimeout(() => {
      const ids = new Set(this.library.entries.keys())
      const removed = [...this.advertised].filter(id => !ids.has(id))
      const offers = [...ids].filter(id => !this.advertised.has(id)).map(id => this.library.entries.get(id).head)
      for (const socket of this.peers.keys()) {
        for (let i = 0; i < removed.length; i += MAX_ENTRIES) this.send(socket, { removed: removed.slice(i, i + MAX_ENTRIES) })
        for (let i = 0; i < offers.length; i += 32) this.send(socket, { offers: offers.slice(i, i + 32) })
      }
      this.advertised = ids
    }, 350)
    this.refresh()
  }

  announce () {
    let remaining = 4
    for (const id of this.wanted) {
      if (this.seeding.has(id)) continue
      this.seeding.set(id, this.swarm.join(topic(id), { server: true, client: false }))
      if (!--remaining) break
    }
  }

  search (id) {
    check(id === '' || video(id))
    if (this.query === id) return
    if (this.lookup) this.lookup.destroy().catch(notify)
    this.query = id
    this.lookup = id ? this.swarm.join(topic(id), { client: true, server: false, limit: 8 }) : null
    if (id) for (const socket of this.peers.keys()) this.send(socket, { find: topic(id).toString('hex') })
    this.refresh()
  }

  offers () {
    const all = new Map()
    for (const remote of this.peers.values()) {
      for (const [id, head] of remote) if (!this.library.entries.has(id)) all.set(id, head)
    }
    return all
  }

  refresh () {
    if (this.closed || this.pending) return
    this.pending = setTimeout(() => {
      this.pending = null
      const items = []
      for (const { head, kind } of this.library.entries.values()) items.push({ ...head, kind })
      const all = [...this.offers().values()]
      if (this.query) all.sort((a, b) => (b.video === this.query) - (a.video === this.query))
      for (const head of all.slice(0, MAX_ENTRIES)) items.push({ ...head, kind: 'remote' })
      this.emit({ type: 'state', blocked: [...this.blocked], peers: this.peers.size, used: this.library.used, items })
    }, 150)
  }

  publish (input) {
    const packet = publish(input, this.library.root)
    this.library.store(packet, 'published')
    this.changed()
    this.emit({ type: 'published', head: packet.head })
  }

  setBlocked (key, enabled) {
    check(typeof key === 'string' && /^[A-Za-z0-9_-]{43}$/.test(key))
    const next = new Set(this.blocked)
    if (enabled) next.add(key)
    else next.delete(key)
    fs.writeFileSync(this.mutedFile + '.tmp', JSON.stringify([...next]), { mode: 0o600 })
    fs.renameSync(this.mutedFile + '.tmp', this.mutedFile)
    this.blocked = next
    if (enabled) {
      for (const remote of this.peers.values()) {
        for (const [id, head] of remote) {
          if (head.key !== key) continue
          remote.delete(id)
          this.requests.delete(id)
        }
      }
      for (const [id, entry] of this.library.entries) {
        if (entry.kind === 'cache' && entry.head.key === key) this.library.remove(id, 'cache')
      }
    }
    this.changed()
  }

  withdraw (id) {
    check(this.library.entries.get(id)?.kind === 'published')
    this.withdrawn.add(id)
    fs.writeFileSync(this.blockFile + '.tmp', JSON.stringify([...this.withdrawn]), { mode: 0o600 })
    fs.renameSync(this.blockFile + '.tmp', this.blockFile)
    this.library.remove(id, 'published')
    this.changed()
  }

  request (id, user = true, tried = new Set()) {
    if (this.library.entries.has(id)) {
      if (user) {
        const { head, score } = this.library.read(id)
        this.emit({ type: 'score', head, score })
      }
      return
    }
    const active = this.requests.get(id)
    if (active) { active.user ||= user; return }
    for (const [socket, remote] of this.peers) {
      if (!remote.has(id) || tried.has(socket)) continue
      tried.add(socket)
      this.requests.set(id, { socket, user, tried, until: Date.now() + 15000 })
      this.send(socket, { get: id })
      return
    }
    if (user) this.error('No copy is available. Try again when more peers are online.')
    this.cooldown.set(id, Date.now() + 60000)
  }

  maintain () {
    if (this.closed) return
    this.announce()
    for (const [id, r] of [...this.requests]) {
      if (r.until > Date.now()) continue
      this.requests.delete(id)
      this.request(id, r.user, r.tried)
    }
    for (const [id, expiry] of this.cooldown) if (expiry < Date.now()) this.cooldown.delete(id)
    if (!this.budget || this.requests.size) return
    let mostAvailable = 0
    for (const { kind, head } of this.library.entries.values()) {
      if (kind === 'cache') mostAvailable = Math.max(mostAvailable, this.copies(head.id))
    }
    let best = null
    let fewest = 20
    for (const [id, h] of this.offers()) {
      if (this.withdrawn.has(id) || this.cooldown.has(id) || h.size * 1.34 > this.budget) continue
      const count = this.copies(id)
      if (this.library.used + h.size * 1.34 + 1024 > this.budget && count >= mostAvailable) continue
      if (count < fewest) { best = id; fewest = count }
    }
    if (best) this.request(best, false)
  }

  async close () {
    this.closed = true
    clearInterval(this.timer)
    clearTimeout(this.pending)
    clearTimeout(this.broadcast)
    await this.swarm?.destroy()
  }
}
module.exports = { Peer, topic }
