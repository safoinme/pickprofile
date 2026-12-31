const byId = id => document.getElementById(id)
const reduced = matchMedia('(prefers-reduced-motion: reduce)')
const options = [...byId('options').children], ends = [...byId('ends').children]
const press = (buttons, on) => buttons.forEach(b => b.setAttribute('aria-pressed', b === on))
function lift(e) {
  if (!reduced.matches) e.animate([{transform:'translateY(5px)',opacity:.76},{transform:'none',opacity:1}],{duration:260,easing:'ease-out'})
}
// A button carries its pictures: data-l for light, data-d for dark.
function show(image, b) {
  image.previousElementSibling.srcset = b.dataset.d
  image.src = b.dataset.l
}
const fetched = new Set()
function ready(buttons, mode) {
  for (const b of buttons) {
    const url = b.dataset[mode || (isDark() ? 'd' : 'l')]
    if (url && !fetched.has(url)) { fetched.add(url); new Image().src = url }
  }
}
// Pictures behind a button are fetched before anyone gets there, so a click never waits.
addEventListener('load', () => setTimeout(() => ready(options), 300))
const near = (id, then) => new IntersectionObserver((seen, eye) => {
  if (seen[0].isIntersecting) { eye.disconnect(); then() }
}, {rootMargin:'700px'}).observe(byId(id))

function pick(i) {
  show(byId('pick'), options[i])
  press(options, options[i]); press(ends, ends[i])
  byId('result').innerHTML = options[i].dataset.says
}
options.forEach((b, i) => { b.onclick = () => pick(i) })
ends.forEach((b, i) => { b.onclick = () => pick(i) })
addEventListener('keydown', e => {
  if (e.metaKey || e.ctrlKey || e.altKey || e.shiftKey || e.repeat || !/^[1-4]$/.test(e.key)) return
  if (e.target !== document.body && !byId('try').contains(e.target)) return
  const r = byId('try').getBoundingClientRect()
  if (r.top < innerHeight && r.bottom > 0) pick(e.key - 1)
})

const again = byId('again'), panel = byId('panel'), ask = again.textContent
again.onclick = () => {
  const sent = again.textContent !== ask
  show(panel, sent ? panel : again)
  panel.alt = sent ? 'The hiking plan opened in Personal.' : 'The hiking plan also opened in Family. The first tab is still open in Personal.'
  again.textContent = sent ? ask : again.dataset.back
  lift(panel)
}

const looks = [...byId('choices').children], modes = [...document.querySelector('.switch').children]
let chosen, look = looks.find(b => b.ariaPressed === 'true')
const mode = () => chosen || (isDark() ? 'd' : 'l')
function showLook(b, move = true) {
  look = b
  const image = byId('look'), m = mode()
  image.src = b.dataset[m]
  image.alt = b.textContent + (m === 'd' ? ' in dark mode' : ' in light mode')
  press(looks, b); press(modes, modes[m === 'd' ? 1 : 0])
  if (move) lift(image)
}
const step = n => showLook(looks[(looks.indexOf(look) + n + looks.length) % looks.length])
looks.forEach(b => { b.onclick = () => showLook(b) })
modes.forEach((b, i) => { b.onclick = () => { chosen = 'ld'[i]; ready(looks, chosen); showLook(look) } })
byId('prev').onclick = () => step(-1)
byId('next').onclick = () => step(1)
const modeButton = byId('mode')
function recolour() {
  modeButton.ariaLabel = isDark() ? 'Switch to light mode' : 'Switch to dark mode'
  chosen = ''
  showLook(look, false)
}
modeButton.onclick = () => {
  const next = isDark() ? 'light' : 'dark'
  wanted = next === (system.matches ? 'dark' : 'light') ? null : next
  try { wanted ? localStorage.setItem('mode', wanted) : localStorage.removeItem('mode') } catch {}
  setMode()
  recolour()
  ready([...options, again, ...looks])
}
system.onchange = () => { if (!wanted) recolour() }
recolour()
near('again', () => ready([again]))
near('looks', () => ready(looks, mode()))

const openPrivacy = () => { if (location.hash === '#privacy') byId('privacy').open = true }
addEventListener('hashchange', openPrivacy)
openPrivacy()

const film = document.querySelector('video'), start = byId('start')
const rest = on => { film.controls = !on; start.hidden = !on }
rest(true)
start.onclick = () => { rest(false); film.focus({preventScroll:true}); film.play().catch(() => rest(true)) }
film.onended = () => rest(true)
