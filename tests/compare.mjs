// Compare the public, pure planning operations. The source hashes are checked
// before extraction. Provide a platform value without mutating Node's process.
import assert from 'node:assert/strict'
import { readFileSync, writeFileSync } from 'node:fs'
import { cases } from './vectors.mjs'

const text = readFileSync('Cargo.ts', 'utf8')
function between(start, stop) {
  const a = text.indexOf(start)
  const b = text.indexOf(stop, a)
  assert(a >= 0 && b > a)
  return text.slice(a, b)
}
writeFileSync('planner.mts', [
  'import { binarySuffix } from "./CargoPlatform.ts"',
  'import { parse as parseToml } from "smol-toml"',
  'export const process = { platform: "linux" }',
  between('const optionalArray', 'export const appSetFilter'),
  between('export const maximumMetadataDepth', 'const requireAtMostOneSelector'),
].join('\n'))
const reference = await import('./planner.mts')

const plans = []
const counts = new Map()
for (const { rule, mode, selection, opts, windows } of cases()) {
  const id = 'Cargo.' + rule[0].toUpperCase() + rule.slice(1)
  const attrs = { ...opts }
  if (opts.config !== undefined) attrs.config = { path: opts.config }
  reference.process.platform = windows ? 'win32' : 'linux'
  const args = reference.packageArgs(id, attrs, selection, mode)
  const outputs = reference.binaries(attrs, [selection])
  const options = Object.fromEntries(Object.entries(opts).map(([k, v]) => [
    k.replace(/[A-Z]/g, c => '_' + c.toLowerCase()), v,
  ]))
  plans.push({ rule, mode, selection, options, windows, args, outputs })
  counts.set(id, (counts.get(id) ?? 0) + 1)
}
assert.equal(counts.size, 8)
assert.equal(plans.length, 2054)
writeFileSync('plans.json', JSON.stringify(plans))

const checks = []
function check(src, filter = {}) {
  let facts
  try {
    facts = reference.manifestFacts(src)
  } catch {
    checks.push({ src, filter, outcome: 'rejected', name: null })
    return
  }
  let outcome
  try {
    outcome = reference.metadataMatches(facts.metadata, filter) ? 'matches' : 'different'
  } catch (e) {
    if (!(e instanceof RangeError)) throw e
    outcome = e.message.includes('too deep') ? 'deep' : 'budget'
  }
  checks.push({ src, filter, outcome, name: facts.name ?? null })
}
const manifests = readFileSync('manifests.sha256', 'utf8').trim().split('\n')
assert.equal(manifests.length, 6)
for (const line of manifests) {
  const src = readFileSync(line.split('  ')[1], 'utf8')
  check(src)
  check(src, { aomi: { skip: true } })
}
for (const rhs of [
  '1', '1.0', '-0.0', 'true', 'false', '"1"', '"λ"', '"λ\\n"', '2026-01-02',
  '12:14:00', '2026-01-02T13:00:00', '2026-01-02T13:00:00Z', '"2026-01-02"',
  '[1]', '[]', '{a=1,b=2}', '{a={b=true}}', '9007199254740991', '9007199254740992.0',
]) {
  for (const x of [0, 1, true, false, '1', 'λ', 'λ\n', '2026-01-02', 9007199254740991,
    9007199254740992, null, {}, { year: 2026 }, [], [1], { a: 1 }, { a: { b: true } }]) {
    check('package.name="app"\npackage.metadata.x=' + rhs, { x })
  }
}
for (const src of [
  'package.metadata.a.b=1', 'package.metadata.a={b=1}', '[package.metadata.a]\nb=1',
  'package.name=2', 'package.metadata=1979-05-27', '[[package.metadata]]\nconstructor=1',
  '[[package.metadata.targets]]\nx=true', 'package.metadata.list=[{constructor=1}]',
  'outside=9007199254740992', 'unrelated.constructor=1', 'bad=]', 'package.name=2026-01-02',
]) {
  for (const query of [{}, { a: { b: 1 } }, { missing: null }, { targets: {} },
    { toString: {} }, JSON.parse('{"__proto__":{}}')]) check(src, query)
}
for (const depth of [0, 1, 30, 31, 32, 33, 34]) {
  const src = 'package.metadata.' + 'p.'.repeat(depth) + 'v=1'
  for (const leaf of [{}, { v: 1 }, { v: false }]) {
    let filter = leaf
    for (let i = 0; i < depth; ++i) filter = { p: filter }
    check(src, filter)
  }
}
// Exactly 10,000 comparisons across 100 branches. Missing members count too.
let src = ''
const all = {}
for (let i = 0; i < 100; ++i) {
  const k = 'g' + i
  src += '[package.metadata.' + k + ']\n'
  all[k] = {}
  for (let j = 0; j < 99; ++j) {
    src += 'k' + j + '=true\n'
    all[k]['k' + j] = true
  }
}
check(src, all)
check(src, { ...all, missing: null })
check(src, { missing: null, ...all })
check(src, { ...all, 1: null })
for (const kind of ['matches', 'different', 'rejected', 'deep', 'budget']) {
  assert(checks.some(row => row.outcome === kind))
}
writeFileSync('checks.json', JSON.stringify(checks))
console.log('Reference cases', plans.length, 'plans,', checks.length, 'manifest queries')
