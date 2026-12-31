// Safari plays a video only if the server can send part of it, and Cloudflare Pages always sends all of it.
export async function onRequestGet({ request, env }) {
  const file = await env.ASSETS.fetch(new Request(request.url))
  const range = /^bytes=(\d+)-(\d*)$/.exec(request.headers.get('range') || '')
  const headers = new Headers(file.headers)
  headers.set('accept-ranges', 'bytes')
  if (!range || file.status !== 200) return new Response(file.body, { status: file.status, headers })
  const all = await file.arrayBuffer(), size = all.byteLength
  const from = +range[1], to = Math.min(range[2] ? +range[2] : size - 1, size - 1)
  headers.delete('content-length')
  if (from > to) { headers.set('content-range', `bytes */${size}`); return new Response(null, { status: 416, headers }) }
  headers.set('content-range', `bytes ${from}-${to}/${size}`)
  return new Response(all.slice(from, to + 1), { status: 206, headers })
}
