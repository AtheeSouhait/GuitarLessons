const fs = require('node:fs')
const path = require('node:path')
const { unpack, check } = require('./score')

module.exports = class Library {
  constructor (root) {
    this.root = root
    this.entries = new Map()
    this.used = 0
    for (const kind of ['published', 'cache']) {
      const dir = path.join(root, kind)
      fs.mkdirSync(dir, { recursive: true, mode: 0o700 })
      for (const id of fs.readdirSync(dir)) {
        if (!/^[0-9a-f]{64}$/.test(id)) continue
        const file = path.join(dir, id)
        try {
          const stat = fs.statSync(file)
          check(stat.size < 1500000 && !this.entries.has(id))
          const { head } = unpack(JSON.parse(fs.readFileSync(file)))
          check(head.id === id)
          this.entries.set(id, { head, kind, file, bytes: stat.size, last: stat.mtimeMs })
          if (kind === 'cache') this.used += stat.size
        } catch {
          if (kind === 'cache') fs.unlinkSync(file)
          else this.damaged = true
        }
      }
    }
  }

  read (id) {
    const entry = this.entries.get(id)
    const packet = JSON.parse(fs.readFileSync(entry.file))
    const { head, score } = unpack(packet)
    check(head.id === id)
    entry.last = Date.now()
    return { head, body: packet.body, score }
  }

  remove (id, kind) {
    const entry = this.entries.get(id)
    check(entry && entry.kind === kind)
    fs.unlinkSync(entry.file)
    if (entry.kind === 'cache') this.used -= entry.bytes
    this.entries.delete(id)
  }

  // Prefer rare lessons. For equal copy counts, evict the least recently used.
  makeRoom (budget, copies, incoming = null) {
    const candidates = [...this.entries.values()].filter(e => e.kind === 'cache')
    candidates.sort((a, b) => copies(b.head.id) - copies(a.head.id) || a.last - b.last)
    const victims = []
    let used = this.used
    for (const entry of candidates) {
      if (used <= budget || (incoming && copies(entry.head.id) <= copies(incoming))) break
      used -= entry.bytes
      victims.push(entry.head.id)
    }
    if (used > budget) return false
    for (const id of victims) this.remove(id, 'cache')
    return true
  }

  store (packet, kind, budget, copies) {
    const { head } = unpack(packet)
    const old = this.entries.get(head.id)
    if (old && (old.kind === 'published' || kind === 'cache')) return false
    const data = JSON.stringify({ head, body: packet.body })
    const bytes = Buffer.byteLength(data)
    if (kind === 'cache' && !this.makeRoom(budget - bytes, copies, head.id)) return false
    const file = path.join(this.root, kind, head.id)
    fs.writeFileSync(file + '.tmp', data, { mode: 0o600 })
    fs.renameSync(file + '.tmp', file)
    if (old) this.remove(head.id, 'cache')
    this.entries.set(head.id, { head, kind, file, bytes, last: Date.now() })
    if (kind === 'cache') this.used += bytes
    return true
  }
}
