const fmt = n => n.toLocaleString('en-US')
const pct = (n, total) => total ? (n * 100 / total).toFixed(1) + '%' : '—'
const shortDate = day => new Date(day + 'T00:00Z').toLocaleDateString('en-US', {day:'numeric', month:'short', timeZone:'UTC'})
const number = (map, name) => map[name] || 0

export function report(days, rows, lifetime) {
  const totals = {}
  const daily = Object.fromEntries(days.map(d => [d, {}]))
  for (const {day,event,n} of rows) {
    daily[day][event] = n
    totals[event] = (totals[event] || 0) + n
  }
  const count = name => number(totals, name)
  const steps = [['Homepage views','view'], ['Started the film','film'], ['Reached the end','finish'], ['Then clicked Download for Mac','finish_click']]
  const other = [['Mac clicks after starting the film','film_click'],['Film completion rate',null]]
  const peak = Math.max(1, ...days.map(day => number(daily[day],'served')))
  const series = days.map((day,i) => {
    const n = number(daily[day],'served')
    const label = shortDate(day)
    return '<div title="' + label + ' · ' + fmt(n) + '" class="column">' +
      '<b>' + (days.length <= 7 ? fmt(n) : '') + '</b><i style="height:' + (n ? 100*n/peak : 0) + 'px"></i>' +
      '<small>' + (days.length <= 7 || (i%Math.ceil(days.length/5) === 0 && days.length-i>2) ? label : '') + '</small></div>'
  }).join('')
  const dates = days.length === 1 ? shortDate(days[0]) : shortDate(days[0]) + ' – ' + shortDate(days.at(-1))
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Download report · Guitar Lessons</title>
<style>
:root{color-scheme:light;--ink:#172f2c;--accent:#186a5a;--grey:#516761;--line:#d7ded3;--gold:#ffc472}
*{box-sizing:border-box}
body{margin:0;background:#f8f5ed;color:var(--ink);font:15px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;font-variant-numeric:tabular-nums}
main{width:min(1100px,92vw);margin:auto;padding:28px 0 50px}
header,.row,.column,nav,.stats,.panels,.chart{display:flex;align-items:center;justify-content:space-between;gap:12px}
header{border-bottom:1px solid var(--line);padding-bottom:20px;font-weight:650}
header span,small,p{color:var(--grey)}
header span{margin-left:12px;font-weight:400}
a{color:var(--accent)}
nav{gap:2px;background:#e6e9df;padding:4px;border-radius:30px}
nav a{color:inherit;font-size:14px;text-decoration:none;padding:7px 15px;border-radius:24px}
a[aria-current]{background:white;box-shadow:0 1px 3px #1833221a}
h1,h2{font:normal 48px/1.1 Georgia,serif;letter-spacing:-.04em;margin:0}
h2{font-size:28px;margin-bottom:16px}
.period{margin:32px 0 24px}
.stats{gap:0;background:var(--ink);color:white;padding:26px 0;border-radius:18px}
.stats>div{flex:1;padding:0 26px}
.stats>div+div{border-left:1px solid #ffffff36}
.stats strong{display:block;font-size:42px;line-height:1.35;letter-spacing:-1px}
.stats>div:first-child strong{color:var(--gold)}
.stats small{display:block;color:#e1ede7}
.panels{gap:24px;align-items:stretch;margin:24px 0}
section{padding:26px;background:#fffefa;border:1px solid var(--line);border-radius:18px;min-width:0;flex:1}
section p{font-size:14px;margin:10px 0 0}
.row em{font-style:normal;color:var(--grey)}
.bar{background:#e7eee7;border-radius:4px;margin:6px 0 14px;overflow:hidden}
.bar i{display:block;background:#257561;height:10px;border-radius:4px}
.chart{gap:2px;height:148px;align-items:end;margin:6px auto 20px}
.column{flex:1;justify-content:flex-end;flex-direction:column;min-width:0;gap:4px}
.column i{background:#ba5725;border-radius:4px 4px 0 0;width:min(78%,68px);min-height:2px}
.column small{height:19px;white-space:nowrap}
.extra{display:grid;grid-template-columns:repeat(2,1fr);gap:14px;margin-top:20px}
.extra div{border-top:1px solid var(--line);padding-top:10px;color:var(--grey);font-size:14px}
.extra b{display:block;color:var(--ink);font-size:21px}
details{margin-top:18px}summary{cursor:pointer;font-weight:600}
.scroll{overflow:auto}
table{width:100%;text-align:right;border-collapse:collapse;white-space:nowrap;font-size:14px}
th,td{padding:10px;border-bottom:1px solid var(--line)}
th:first-child{text-align:left}
@media(max-width:800px){.panels,header,.period{flex-direction:column;align-items:stretch}.stats{display:grid;grid-template-columns:1fr 1fr;gap:20px 0}.stats>div{padding:0 16px}.stats>div:nth-child(3){border:none}.stats strong{font-size:32px}.period{margin:20px 0}h1{font-size:39px}section{padding:18px}nav a{padding:6px 11px}.column small{font-size:10px}}
</style></head><body><main>
<header><div>Guitar Lessons <span>Private report</span></div>
<nav aria-label="Reporting period">${[1,7,30,90].map(n => '<a href="?days='+n+'"'+(days.length===n?' aria-current="page"':'')+'>'+(n===1?'Today':n+' days')+'</a>').join('')}</nav></header>
<div class="row period"><h1>Mac downloads</h1><span>${dates} · UTC</span></div>
<div class="stats">
<div><small>Downloads started</small><strong>${fmt(count('served'))}</strong></div>
<div><small>Homepage views</small><strong>${fmt(count('view'))}</strong></div>
<div><small>Mac download clicks</small><strong>${fmt(count('mac_click'))}</strong></div>
<div><small>View to click</small><strong>${pct(count('mac_click'),count('view'))}</strong></div>
</div>
<div class="panels"><section><h2>From film to download</h2>
${steps.map(([label,key])=>'<div class="row"><span>'+label+'</span><b>'+fmt(count(key))+' <em> · '+pct(count(key),count('view'))+'</em></b></div><div class="bar"><i style="width:'+Math.min(100,count(key)*100/Math.max(1,count('view')))+'%"></i></div>').join('')}
<p>This path follows actions in order on one page. The totals above include visitors who go straight to the download.</p>
<div class="extra">${other.map(([label,key])=>'<div>'+label+'<b>'+(key ? fmt(count(key)) : pct(count('finish'),count('film')))+'</b></div>').join('')}</div>
</section>
<section><h2>Downloads started by day</h2>
<div class="chart" aria-hidden="true">${series}</div>
<p><b>Downloads started since tracking began</b> · ${fmt(lifetime)}</p>
<p>Each time the server starts a full installer response, it counts once. This includes repeat downloads and direct links. The server cannot confirm a completed save or installation.</p>
<p>Each browser action counts once per page load. Reloading starts another visit. Blocked events and visits across midnight can affect percentages.</p>
${rows.length ? '' : '<p><strong>No activity recorded for this period.</strong></p>'}
</section></div>
<details><summary>Daily totals</summary><div class="scroll"><table>
<thead><tr><th>Day</th><th>Views</th><th>Films</th><th>Finishes</th><th>Click after start</th><th>Click after end</th><th>Mac clicks</th><th>Downloads started</th></tr></thead>
<tbody>${days.slice().reverse().map(d=>'<tr><th scope="row">'+d+'</th>'+['view','film','finish','film_click','finish_click','mac_click','served'].map(k=>'<td>'+fmt(number(daily[d],k))+'</td>').join('')+'</tr>').join('')}</tbody></table></div></details>
</main></body></html>`
}
