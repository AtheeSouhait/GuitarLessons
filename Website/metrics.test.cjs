// Run with node Website/metrics.test.cjs. Only fake DOM events, no network.
const test = require('node:test')
const assert = require('node:assert/strict')
const vm = require('node:vm')
const fs = require('node:fs')
const code = fs.readFileSync(__dirname + '/assets/metrics.js', 'utf8')

function exercise(navigator = {}, protocol = 'https:') {
  const sent = []
  const events = {}
  const location = { origin: 'https://example.test', protocol }
  const document = {
    hidden: true, querySelector: () => document,
    addEventListener(name, fn) { events[name] = fn }
  }
  function fetch(url, init) {
    assert.equal(url, '/_event')
    assert.equal(init.credentials, 'omit')
    assert.equal(init.method, 'POST')
    assert.equal(init.keepalive, true)
    sent.push(init.body)
    return Promise.resolve()
  }
  vm.runInNewContext(code, {document, location, navigator, fetch})
  events.DOMContentLoaded?.()
  assert.deepEqual(sent, [])
  document.hidden = false
  events.visibilitychange?.()
  const click = (pathname, origin = location.origin) => events.click?.({target:{closest: () => ({pathname,origin})}})
  return {sent,events,click}
}
test('film, replay and multiple Mac buttons count once per page', () => {
  const {sent,events:e,click} = exercise()
  for (let i = 0; i < 2; i++) {
    e.playing()
    e.ended()
    click('/test.dmg')
  }
  assert.deepEqual(sent, ['view','film','finish','mac_click','film_click','finish_click'])
})
test('a direct click followed by a film start does not count as a film conversion', () => {
  const {sent,events:e,click} = exercise()
  click('/test.dmg.sha256')
  click('/test.dmg', 'https://other.test')
  click('/test.glesson')
  click('/test.dmg')
  e.playing()
  assert.deepEqual(sent,['view','mac_click','film'])
})
test('partial viewing and a later completion have separate counters', () => {
  const {sent,events:e,click} = exercise()
  e.playing()
  click('/test.dmg')
  e.ended()
  assert.deepEqual(sent,['view','film','mac_click','film_click','finish'])
  click('/test.dmg')
  assert.equal(sent.at(-1), 'finish_click')
})
test('offline and privacy signals suppress browser events', () => {
  for (const {sent,click} of [exercise({globalPrivacyControl:true}),exercise({doNotTrack:'1'}),exercise({},'file:')]) {
    click('/test.dmg')
    assert.deepEqual(sent,[])
  }
})
