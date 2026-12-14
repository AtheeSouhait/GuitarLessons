// Keep only the current page's progress in memory. Send fixed event names.
(() => {
  if (!['http:', 'https:'].includes(location.protocol) ||
      navigator.globalPrivacyControl || navigator.doNotTrack === '1') return
  const seen = new Set()
  function count(name) {
    if (seen.has(name)) return
    seen.add(name)
    fetch('/_event', {
      method: 'POST', body: name, keepalive: true, credentials: 'omit',
      headers: { 'X-Lesson-Event': '1' }, referrerPolicy: 'no-referrer'
    }).catch(() => {})
  }
  function view() {
    if (!document.hidden && !document.prerendering) count('view')
  }
  view()
  document.addEventListener('visibilitychange', view)
  document.addEventListener('prerenderingchange', view)
  document.addEventListener('DOMContentLoaded', () => {
    const film = document.querySelector('#cinema video')
    film?.addEventListener('playing', () => { count('view'); count('film') })
    film?.addEventListener('ended', () => { count('view'); count('film'); count('finish') })
    document.addEventListener('click', e => {
      const link = e.target.closest('a[download]')
      if (!link || link.origin !== location.origin || e.defaultPrevented) return
      if (!link.pathname.endsWith('.dmg')) return
      count('view')
      count('mac_click')
      if (seen.has('film')) count('film_click')
      if (seen.has('finish')) count('finish_click')
    })
  })
})()
