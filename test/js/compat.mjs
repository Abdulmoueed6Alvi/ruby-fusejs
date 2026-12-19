// Reads scenarios as JSON on stdin, runs them with Fuse.js and prints the
// results as JSON. Used by test/js_compat_test.rb.
//   { docs, options, queries: [{ query, limit }], index (JSON text, optional),
//     matches: [{ pattern, text, options }] }
import Fuse from 'fuse.js'

const input = JSON.parse(await new Promise((resolve) => {
  let data = ''
  process.stdin.on('data', (chunk) => { data += chunk })
  process.stdin.on('end', () => resolve(data))
}))

const out = input.map((s) => {
  const res = {}
  try {
    const options = { ...(s.options || {}) }
    const index = s.index ? Fuse.parseIndex(JSON.parse(s.index)) : undefined
    const fuse = new Fuse(s.docs || [], options, index)
    for (const op of s.operations || []) {
      if (op.op === 'add') fuse.add(op.doc)
      else if (op.op === 'removeAt') fuse.removeAt(op.index)
      else if (op.op === 'removeRefIndices') fuse.remove((doc, i) => op.indices.includes(i))
    }
    res.results = (s.queries || []).map(({ query, limit }) => {
      try {
        return fuse.search(query, limit === undefined ? undefined : { limit }).map((r) => ({
          refIndex: r.refIndex, score: r.score, matches: r.matches
        }))
      } catch (e) {
        return { error: String(e && e.message) }
      }
    })
    res.index = JSON.stringify(fuse.getIndex())
    res.created = s.createIndexKeys ? JSON.stringify(Fuse.createIndex(s.createIndexKeys, s.docs)) : null
    res.matches = (s.matches || []).map(({ pattern, text, options }) => Fuse.match(pattern, text, options))
  } catch (e) {
    res.error = String(e && e.message)
  }
  return res
})
process.stdout.write(JSON.stringify(out))
