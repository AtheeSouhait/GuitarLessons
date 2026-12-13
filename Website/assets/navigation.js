const developers = document.querySelector('.developers')
const summary = developers.querySelector('summary')
const links = [...developers.querySelectorAll('a')]
function highlightPage () {
  for (const link of links) {
    if (link.href === location.href || (link.pathname !== '/' && link.pathname === location.pathname && !link.hash)) {
      link.setAttribute('aria-current', 'page')
    } else {
      link.removeAttribute('aria-current')
    }
  }
}
highlightPage()
window.addEventListener('hashchange', highlightPage)
developers.addEventListener('keydown', event => {
  if (event.key === 'Escape' && developers.open) {
    developers.open = false
    summary.focus()
  } else if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
    event.preventDefault()
    developers.open = true
    const delta = event.key === 'ArrowDown' ? 1 : -1
    const index = links.indexOf(document.activeElement)
    const start = index < 0 && delta < 0 ? 0 : index
    links[(start + delta + links.length) % links.length].focus()
  }
})
document.addEventListener('click', event => {
  if (!developers.contains(event.target) || event.target.closest('a')) developers.open = false
})
document.addEventListener('focusin', event => {
  if (!developers.contains(event.target)) developers.open = false
})
