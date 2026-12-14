// Only the local app can issue commands. A remote connection never enters this handler.
const { Peer } = require('./peer')
const readline = require('node:readline')
const send = message => process.stdout.write(JSON.stringify(message) + '\n')
const peer = new Peer(process.argv[2], send)
const input = readline.createInterface({ input: process.stdin })
input.on('line', line => {
  try {
    const m = JSON.parse(line)
    switch (m.action) {
      case 'start': return peer.start(m.mb)
      case 'limit': return peer.limit(m.mb)
      case 'search': return peer.search(m.video)
      case 'publish': return peer.publish(m.lesson)
      case 'block': return peer.setBlocked(m.key, true)
      case 'unblock': return peer.setBlocked(m.key, false)
      case 'withdraw': return peer.withdraw(m.id)
      case 'get': return peer.request(m.id)
      case 'refresh': return peer.catalog.refresh({ limit: 12 }).catch(() => peer.error('Discovery failed. Check your connection.'))
    }
  } catch { peer.error('Could not complete this action. Check the lesson format, size and disk space.') }
})
input.on('close', () => process.exit(0))
