import { DurableObject } from 'cloudflare:workers'
import { report } from './report.js'

const clientEvents = new Set([
  'view', 'film', 'finish', 'mac_click', 'film_click', 'finish_click'
])
const day = 86400000
const date = ms => new Date(ms).toISOString().slice(0, 10)

// Only calendar days, fixed counters and totals. No raw event log.
export class DailyTotals extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env)
    this.db = ctx.storage.sql
    this.db.exec('CREATE TABLE IF NOT EXISTS totals (day TEXT, event TEXT, n INTEGER NOT NULL, PRIMARY KEY(day,event))')
  }
  increment(name) {
    if (name !== 'served' && !clientEvents.has(name)) throw Error('Unexpected metric')
    const today = date(Date.now())
    this.db.exec('INSERT INTO totals VALUES (?,?,1) ON CONFLICT(day,event) DO UPDATE SET n=n+1', today, name)
  }
  read(start, end) {
    const rows = this.db.exec('SELECT day,event,n FROM totals WHERE day BETWEEN ? AND ? ORDER BY day', start, end).toArray()
    const { lifetime } = this.db.exec("SELECT COALESCE(SUM(n),0) AS lifetime FROM totals WHERE event='served'").one()
    return { rows, lifetime }
  }
}

function allowed(request, env, url) {
  if (env.LOCAL_REPORT === '1' && url.protocol === 'http:' &&
      ['127.0.0.1','localhost','[::1]'].includes(url.hostname)) return true
  if (!env.REPORT_PASSWORD || !/^[!-~]{24,}$/.test(env.REPORT_PASSWORD)) return false
  const enc = new TextEncoder()
  const expected = enc.encode('Basic ' + btoa('admin:' + env.REPORT_PASSWORD))
  const supplied = enc.encode(request.headers.get('Authorization') || '')
  return expected.byteLength === supplied.byteLength && crypto.subtle.timingSafeEqual(expected, supplied)
}
const noStore = { 'Cache-Control': 'private, no-store', 'X-Robots-Tag': 'noindex, nofollow' }
const status = code => new Response(null, { status: code, headers: noStore })

// Some static asset servers ignore the browser's initial two-byte video probe.
// Only supply a single range if the asset server returned the whole MP4.
async function filmResponse(request, asset) {
  if (asset.status !== 200 || asset.headers.has('Content-Encoding')) return asset
  const headers = new Headers(asset.headers)
  headers.set('Accept-Ranges', 'bytes')
  const full = () => new Response(asset.body, {headers})
  const match = /^bytes=(\d*)-(\d*)$/i.exec(request.headers.get('Range') || '')
  const validator = request.headers.get('If-Range')
  if (request.method !== 'GET' || !match || (!match[1] && !match[2]) ||
      (validator && validator !== headers.get('ETag'))) return full()
  // The local asset binding can omit Content-Length. The film is about 5 MB.
  const data = await asset.arrayBuffer()
  const size = data.byteLength
  const start = match[1] ? Number(match[1]) : Math.max(0, size - Number(match[2]))
  const end = match[1] && match[2] ? Math.min(size - 1, Number(match[2])) : size - 1
  if (start >= size || start > end) {
    return new Response(null, {status:416, headers:{'Content-Range':'bytes */' + size}})
  }
  headers.set('Content-Range', `bytes ${start}-${end}/${size}`)
  headers.set('Content-Length', String(end - start + 1))
  const body = new Uint8Array(data, start, end - start + 1)
  return new Response(body, {status:206, headers})
}

// The notarized installer exceeds the static asset limit. Serve only this build's
// exact file. Never send browser credentials, query strings or cookies upstream.
async function installer(request, env, url, version) {
  if (!['GET', 'HEAD'].includes(request.method)) return status(405)
  const manifest = await env.ASSETS.fetch(new URL('/download.json', url).href)
  if (manifest.status !== 200) return env.ASSETS.fetch(request)
  const { filename, bytes, source } = await manifest.json()
  if ('/' + filename !== url.pathname || !Number.isSafeInteger(bytes) || bytes < 1) return status(404)
  let origin
  if (source === 'github') {
    origin = 'https://github.com/eranshir/GuitarLessons/releases/download/v' + version
  } else if (source === 'local' && env.LOCAL_DOWNLOAD === '1' &&
      url.protocol === 'http:' && ['127.0.0.1', 'localhost', '[::1]'].includes(url.hostname)) {
    origin = 'http://127.0.0.1:8883'
  } else return status(404)
  const range = request.headers.get('Range')
  const headers = { 'Accept-Encoding': 'identity', 'User-Agent': 'GuitarLessons-download' }
  if (range && /^bytes=(?:\d+-\d*|-\d+)$/.test(range)) headers.Range = range
  // Wrangler can exhaust local sockets when its inspector records a large binary.
  // Check the local file first and let the browser transfer it over loopback.
  const local = source === 'local' && request.method === 'GET'
  const upstream = await fetch(origin + '/' + filename,
    { headers, method: local ? 'HEAD' : request.method, redirect: 'follow' })
  if (upstream.status === 416) {
    return new Response(null, {status:416, headers:{'Content-Range':'bytes */' + bytes}})
  }
  const length = Number(upstream.headers.get('Content-Length'))
  const part = upstream.headers.get('Content-Range')
  const match = /^bytes (\d+)-(\d+)\/(\d+)$/.exec(part || '')
  const valid = upstream.status === 200 ? length === bytes :
    upstream.status === 206 && headers.Range && match && Number(match[3]) === bytes &&
    Number(match[2]) < bytes && length > 0 && Number(match[2]) - Number(match[1]) + 1 === length
  if (!valid || !/^(application\/(octet-stream|x-apple-diskimage))\b/i.test(upstream.headers.get('Content-Type') || '')) {
    await upstream.body?.cancel()
    return status(502)
  }
  if (local) return new Response(null, {status:307, headers:{...noStore,
    'Location':origin + '/' + filename, 'Referrer-Policy':'no-referrer'}})
  const response = new Headers({ ...noStore, 'Content-Type': 'application/x-apple-diskimage',
    'Content-Disposition': 'attachment; filename="' + filename + '"', 'Accept-Ranges': 'bytes',
    'Content-Length': String(length), 'X-Content-Type-Options': 'nosniff' })
  if (upstream.status === 206) response.set('Content-Range', part)
  return new Response(upstream.body, { status: upstream.status, headers: response })
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url)
    if (url.hostname === 'www.guitar-lessons.studio' ||
        (url.hostname === 'guitar-lessons.studio' && url.protocol !== 'https:')) {
      url.protocol = 'https:'
      url.host = 'guitar-lessons.studio'
      url.port = ''
      return Response.redirect(url.href, 308)
    }
    const path = url.pathname
    const headers = request.headers
    const totals = () => env.TOTALS.getByName('website-v1')
    const record = name => ctx.waitUntil(
      Promise.resolve().then(() => totals().increment(name)).catch(() => console.warn('Counter unavailable'))
    )
    if (path === '/_stats') {
      if (request.method !== 'GET') return status(405)
      if (!allowed(request, env, url)) {
        if (!env.REPORT_PASSWORD || env.REPORT_PASSWORD.length < 24) return status(404)
        return new Response(null, { status: 401, headers: {
          ...noStore, 'WWW-Authenticate': 'Basic realm="Guitar Lessons report"'
        } })
      }
      const length = [1, 7, 30, 90].includes(Number(url.searchParams.get('days'))) ? Number(url.searchParams.get('days')) : 7
      const now = Date.now()
      const days = Array.from({length}, (_,i) => date(now - (length-1-i)*day))
      const { rows, lifetime } = await totals().read(days[0], days.at(-1))
      return new Response(report(days, rows, lifetime), { headers: {
        ...noStore, 'Content-Type': 'text/html; charset=utf-8', 'Referrer-Policy': 'no-referrer',
        'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'"
      } })
    }
    if (path === '/_event') {
      if (request.method !== 'POST') return status(405)
      if (headers.get('Origin') !== url.origin || headers.get('X-Lesson-Event') !== '1') return status(403)
      if (headers.get('Sec-GPC') === '1' || headers.get('DNT') === '1') return status(204)
      const size = Number(headers.get('Content-Length'))
      if (!size || size > 32) return status(413)
      const name = await request.text()
      if (!clientEvents.has(name)) return status(400)
      record(name)
      return status(204)
    }
    const dmg = /^\/Guitar-Lessons-(\d+(?:\.\d+)+)-arm64\.dmg$/.exec(path)
    const result = dmg ? await installer(request, env, url, dmg[1]).catch(() => status(502))
                       : await env.ASSETS.fetch(request)
    if (path === '/film.mp4') return filmResponse(request, result)
    if (request.method === 'GET' && /^\/Guitar-Lessons-[\d.]+-(?:arm64|universal|x86_64)\.dmg$/.test(path) &&
        ((result.status === 200 && result.headers.get('Content-Type')?.startsWith('application/x-apple-diskimage')) ||
         (env.LOCAL_DOWNLOAD === '1' && result.status === 307 &&
          result.headers.get('Location') === 'http://127.0.0.1:8883' + path)) &&
        !headers.has('Range') && !headers.has('If-Range') &&
        !/prefetch/i.test([headers.get('Sec-Purpose'),headers.get('Purpose')].join(' '))) {
      record('served')
    }
    return result
  }
}
