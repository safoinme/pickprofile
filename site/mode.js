// Light or dark. It follows the system until the button is used, and again once both agree.
// This runs before anything is drawn, so a saved choice never flashes the other colours.
const system = matchMedia('(prefers-color-scheme: dark)')
let wanted = null
try { wanted = localStorage.getItem('mode') } catch {}
const isDark = () => wanted ? wanted === 'dark' : system.matches
const scheme = '(prefers-color-scheme:'
const night = [...document.styleSheets[0].cssRules].find(r => r.media && r.media.mediaText.includes('color-scheme')).media
// Everything that asks for a scheme gets a plain yes or no instead.
const answer = asked => wanted ? asked.includes('dark') === isDark() ? 'all' : 'not all' : asked
function tint(e) {
  e.dataset.asked ||= e.media
  e.media = answer(e.dataset.asked)
}
function setMode() {
  night.mediaText = answer(scheme + 'dark)')
  document.documentElement.style.colorScheme = wanted || ''
  document.querySelectorAll('[media*=color-scheme],[data-asked]').forEach(tint)
}
if (wanted) {
  setMode()
  const eye = new MutationObserver(setMode)
  eye.observe(document, {childList:true, subtree:true})
  addEventListener('DOMContentLoaded', () => { eye.disconnect(); setMode() })
}
