// Makes the site's pictures from the app's own: node site/pictures.mjs <folder of PNGs> <poster.png>
// It needs `npm i sharp` somewhere NODE_PATH or a parent folder can see. The results are kept in the repository.
import {createRequire} from 'node:module'
import fs from 'node:fs'
import path from 'node:path'
const sharp = createRequire(process.env.SHARP || import.meta.url)('sharp')
const [,, from, poster] = process.argv, to = path.join(import.meta.dirname, 'static/img')
const names = ['youtube-1','youtube-2','youtube-3','youtube-always','panel-docs','panel-classroom','panel-slack','move-before','move-after','move-changed',
  ...['pegs','aperture','signs','hop','rings','doors','keys','print','field','blood'].map(n => 'look-' + n)]
// 4:4:4 keeps small coloured letters sharp.
const avif = (image, quality) => image.avif({quality, effort:7, chromaSubsampling:'4:4:4'})
await Promise.all(names.flatMap(n => ['light','dark'].map(m => avif(sharp(`${from}/${n}-${m}.png`), 68).toFile(`${to}/${n}-${m}.avif`))))
await avif(sharp(poster).resize(1920), 60).toFile(`${to}/poster.avif`)
