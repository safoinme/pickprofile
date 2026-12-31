const byId = id => document.getElementById(id)
const reduced = matchMedia('(prefers-reduced-motion: reduce)')
const picker = document.querySelector('.picker')
const hats = [...byId('hats').children], keys = [...byId('keyrow').children]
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
addEventListener('load', () => setTimeout(() => ready(hats), 300))
const near = (id, then) => new IntersectionObserver((seen, eye) => {
  if (seen[0].isIntersecting) { eye.disconnect(); then() }
}, {rootMargin:'700px'}).observe(byId(id))

const hint = byId('result').innerHTML
function point(i) {
  picker.style.setProperty('--tip', (23.48 + i * 17.7) + '%')
  if (hats[i].dataset.l) show(byId('pick'), hats[i])
}
function pick(i) {
  const name = hats[i].dataset.name, focus = byId('options').contains(document.activeElement)
  point(i)
  byId('options').hidden = true
  byId('opened').hidden = false
  byId('choice').textContent = name
  byId('choice').className = 'profile' + i
  lift(byId('opened'))
  if (focus) byId('reset').focus({preventScroll:true})
  press(hats, hats[i]); press(keys, keys[i])
  byId('result').innerHTML = i === 3 ? '<strong>Safari</strong> Opens in the browser as a whole.' : 'Your video opens in <strong>' + name + '.</strong>'
}
hats.forEach((b, i) => { b.onclick = () => pick(i); b.onpointerenter = b.onfocus = () => point(i) })
keys.forEach((b, i) => { b.onclick = () => pick(i) })
byId('reset').onclick = () => {
  byId('opened').hidden = true
  byId('options').hidden = false
  point(0); press(hats, hats[0]); press(keys, keys[0])
  byId('result').innerHTML = hint
  hats[0].focus({preventScroll:true})
}
addEventListener('keydown', e => {
  if (e.metaKey || e.ctrlKey || e.altKey || e.shiftKey || e.repeat || !/^[1-4]$/.test(e.key)) return
  if (e.target !== document.body && !picker.parentElement.contains(e.target)) return
  const r = picker.getBoundingClientRect()
  if (r.top < innerHeight && r.bottom > 0) pick(e.key - 1)
})
byId('second').onclick = () => {
  const seen = byId('sailing').hidden
  byId('sailing').hidden = !seen
  byId('remember').hidden = seen
  byId('payoff').textContent = seen ? 'Straight to Personal. No need to choose again.' : 'The next video goes straight there.'
  byId('second').firstChild.textContent = seen ? 'Show the rule again ' : 'Try the next YouTube link '
  lift(byId(seen ? 'sailing' : 'remember'))
}
const rules = [...byId('examples').children], steps = [...byId('steps').content.children]
function explain(b, step) {
  const s = step == null ? b : steps[step], image = byId('ruleImage'), compare = byId('compare')
  show(image, s)
  byId('reason').innerHTML = s.dataset.why
  image.alt = 'PickProfile menu bar panel. ' + byId('reason').textContent
  compare.hidden = !s.dataset.next
  compare.textContent = s.dataset.next || ''
  compare.onclick = () => step === 1 ? explain(b) : explain(b, step == null ? 0 : step + 1)
  press(rules, b)
  lift(image)
}
rules.forEach(b => { b.onclick = () => explain(b) })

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
  ready([...hats, ...rules, ...steps, ...looks])
}
system.onchange = () => { if (!wanted) recolour() }
recolour()
near('rules', () => ready([...rules, ...steps]))
near('looks', () => ready(looks, mode()))

const install = () => { if (location.hash === '#install') byId('install').open = true }
document.querySelector('.early').onclick = () => { byId('install').open = true }
addEventListener('hashchange', install)
install()

const film = document.querySelector('video'), start = byId('start')
const rest = on => { film.controls = !on; start.hidden = !on }
rest(true)
start.onclick = () => { rest(false); film.focus({preventScroll:true}); film.play().catch(() => rest(true)) }
film.onended = () => rest(true)
