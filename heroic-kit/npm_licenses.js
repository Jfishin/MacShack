// SPDX-License-Identifier: GPL-3.0-or-later
// The license and notice files of every npm package bundled into the kit's backend/main.js and frontend/, as each
// package publishes them, into LICENSES/npm/<name>@<version>/ (a scoped name's slash becomes +: @mui+material@5.17.1).
// LICENSES/npm/README names the packages and says which publish no such file. Run by build.sh with the pinned node:
//   node npm_licenses.js <LICENSES/npm> <modules-*.txt>...
// Each list holds bundled file paths (shell/vite.modules.ts); a file's package is the folder after its last node_modules.
'use strict'
const fs = require('fs')
const path = require('path')

const [out, ...lists] = process.argv.slice(2)
const packages = new Map()   // name@version -> { dir, name, version, license, bundles }
for (const list of lists) {
  const bundle = path.basename(list, '.txt').replace(/^modules-/, '')
  for (const file of fs.readFileSync(list, 'utf8').split('\n').filter(Boolean)) {
    const m = file.match(/^(.*\/node_modules\/(?:@[^/]+\/)?[^/]+)\//)
    if (!m) continue
    const pkg = JSON.parse(fs.readFileSync(path.join(m[1], 'package.json'), 'utf8'))
    const key = `${pkg.name}@${pkg.version}`
    if (!packages.has(key)) {
      const license = typeof pkg.license === 'string' ? pkg.license : pkg.license?.type
      packages.set(key, { dir: m[1], license: license || 'none given', bundles: new Set() })
    }
    packages.get(key).bundles.add(bundle)
  }
}
if (packages.size === 0) throw new Error('no bundled npm packages listed')

fs.rmSync(out, { recursive: true, force: true })
fs.mkdirSync(out, { recursive: true })
const lines = []
const missing = []
for (const key of [...packages.keys()].sort()) {
  const p = packages.get(key)
  const notices = fs.readdirSync(p.dir).filter((f) => /^(licen[cs]e|copying|notice)/i.test(f) &&
    fs.statSync(path.join(p.dir, f)).isFile()).sort()
  const dest = path.join(out, key.replace('/', '+'))
  if (notices.length) fs.mkdirSync(dest, { recursive: true })
  else missing.push(`  ${key} (license in its package.json: ${p.license})`)
  for (const f of notices) fs.copyFileSync(path.join(p.dir, f), path.join(dest, f))
  lines.push(`  ${key}  ${p.license}  [${[...p.bundles].sort().join(', ')}]`)
}
fs.writeFileSync(path.join(out, 'README'), [
  'npm packages bundled into the Heroic kit: main = backend/main.js, renderer = frontend/.',
  'Each folder <name>@<version> (a scoped name\'s slash written as +) holds the license and notice files the package',
  'publishes, unchanged. Package, license (from its package.json), bundles:',
  ...lines,
  '',
  `Packages that publish no license or notice file (${missing.length}):`,
  ...(missing.length ? missing : ['  none']),
  ''
].join('\n'))
console.log(`==> licenses of ${packages.size} bundled npm packages (${missing.length} without a license file)`)
