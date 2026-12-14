// Exercise the production download path without a GitHub release or network.
const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const vm = require('node:vm')
const path = require('node:path')
const src = fs.readFileSync(path.join(__dirname, 'worker.js'), 'utf8')
  .replace(/^import .*$/gm, '').replace('export class','class').replace('export default {', 'worker = {')
const name = 'Guitar-Lessons-0.17-arm64.dmg'
const base = 'https://guitar-lessons.studio/'
async function probe({source='github', filename=name, range, code=200, size=4, host=base, mime='application/octet-stream'}={}) {
  const calls = [], events = [], tasks = []
  const context = {URL, Response, Headers, DurableObject:class {}, fetch:async (url, options) => {
    calls.push({url,options})
    const headers = {'Content-Length':String(size),'Content-Type':mime,'Set-Cookie':'no'}
    if (code === 206) headers['Content-Range'] = 'bytes 1-2/4'
    return new Response(code === 206 ? 'bc' : 'abcd', {headers,status:code})
  }}
  vm.runInNewContext(src,context)
  const env = {
    TOTALS:{getByName:()=>({increment:e=>events.push(e)})},
    ASSETS:{fetch:async url => {
      assert.equal(url,base+'download.json')
      return Response.json({source,filename:name,bytes:4})
    }}
  }
  const request = new Request(host+filename+'?ignored=1',{headers:{
    'Authorization':'private', 'Cookie':'private', ...(range?{Range:range}:{})
  }})
  const res = await context.worker.fetch(request,env,{waitUntil:p=>tasks.push(p)})
  await Promise.all(tasks)
  return {calls,events,res}
}

test('fixed release path and no credential forwarding', async () => {
  const {calls,events,res} = await probe()
  assert.equal(calls[0].url,'https://github.com/eranshir/GuitarLessons/releases/download/v0.17/'+name)
  assert.equal(JSON.stringify(calls).includes('private'),false)
  assert.equal(await res.text(),'abcd')
  assert.equal(res.headers.get('Set-Cookie'),null)
  assert.equal(res.headers.get('Content-Type'),'application/x-apple-diskimage')
  assert.deepEqual(events,['served'])
})
test('range requests resume without inflating counts', async () => {
  const {calls,events,res} = await probe({range:'bytes=1-2',code:206,size:2})
  assert.equal(res.status,206)
  assert.equal(calls[0].options.headers.Range,'bytes=1-2')
  assert.equal(res.headers.get('Content-Range'),'bytes 1-2/4')
  assert.equal(await res.text(),'bc')
  assert.deepEqual(events,[])
})
test('no other version, local preview or invalid file passes', async () => {
  for (const opts of [{filename:name.replace('0.17','0.18')},{source:'local'}]) {
    const {res,calls}=await probe(opts)
    assert.equal(res.status,404)
    assert.equal(calls.length,0)
  }
  for (const opts of [{size:3},{code:500},{mime:'text/html'}]) {
    const {res,events}=await probe(opts)
    assert.equal(res.status,502)
    assert.equal(events.length,0)
  }
})
test('www redirects to the secure main domain',async()=>{
  const {res}=await probe({host:'http://www.guitar-lessons.studio/'})
  assert.equal(res.status,308)
  assert.equal(res.headers.get('Location'),base+name+'?ignored=1')
})
