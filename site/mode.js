// Light, unless the visitor chose dark with the button.
// This runs before anything is drawn, so a saved choice never flashes the other colours.
let wanted = 'light'
try { wanted = localStorage.getItem('mode') || 'light' } catch {}
const isDark = () => wanted === 'dark'
const scheme = '(prefers-color-scheme:'
const night = [...document.styleSheets[0].cssRules].find(r => r.media && r.media.mediaText.includes('color-scheme')).media
// Everything that asks for a scheme gets a plain yes or no instead.
const answer = asked => asked.includes('dark') === isDark() ? 'all' : 'not all'
function tint(e) {
  e.dataset.asked ||= e.media
  e.media = answer(e.dataset.asked)
}
function setMode() {
  night.mediaText = answer(scheme + 'dark)')
  document.documentElement.style.colorScheme = wanted
  document.querySelectorAll('[media*=color-scheme],[data-asked]').forEach(tint)
}
setMode()
const eye = new MutationObserver(setMode)
eye.observe(document, {childList:true, subtree:true})
addEventListener('DOMContentLoaded', () => { eye.disconnect(); setMode() })
