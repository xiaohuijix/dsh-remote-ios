// Optional DSH 2.1.0 bridge integration. No network calls, no service restarts.
// node Tools/aa-usage.mjs [--check | --install | --restore] [bridge-directory]
import { readFileSync, writeFileSync, renameSync, existsSync, unlinkSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { homedir } from 'node:os'
import { spawnSync } from 'node:child_process'

const mode = process.argv[2] || '--check'
if (!['--check','--install','--restore'].includes(mode)) throw Error('Use --check, --install or --restore')
const root = resolve(process.argv[3] || join(homedir(),'.dsh','profiles','desktop','node_modules','@agents-anywhere','dsh-bridge-next'))
const pkg = JSON.parse(readFileSync(join(root,'package.json'),'utf8'))
if (pkg.name !== '@agents-anywhere/dsh-bridge-next' || pkg.version !== '2.1.0') {
  throw Error('Only @agents-anywhere/dsh-bridge-next 2.1.0 is supported. No changes made.')
}
const target = join(root,'lib','index.js')
const backup = target + '.before-dsh-usage'
const current = readFileSync(target,'utf8')
const marker = '// DSH Remote: AA usage v1'
const before = existsSync(backup) ? readFileSync(backup,'utf8') : current
if (before.includes(marker) || before.includes('// DSH Remote: AA usage v2')) throw Error('Cannot find an unmodified backup.')
const anchor = 'configurationSeq: Number(projected?.asOfSeq ?? events.at(-1)?.seq ?? -1),'
if (before.split(anchor).length !== 2 || !before.includes('async state(id, snapshot)')) {
  throw Error('Unexpected bridge layout. No changes made.')
}
// Read only the two extra projections into metadata. Never expose the session log.
const snippet = [
  marker,
  '...(() => {',
  '  try {',
  '    const values = live ? projections?.snapshot(live, ["tokenUsage", "contextPressure"])?.values : projected?.values;',
  '    const counts = (source, names) => Object.fromEntries(names.filter(k => Number.isSafeInteger(source?.[k]) && source[k] >= 0).map(k => [k, source[k]]));',
  '    const tokenUsage = counts(values?.tokenUsage, ["uncachedInputTokens", "outputTokens", "cacheReadTokens", "cacheWriteTokens"]);',
  '    const contextPressure = counts(values?.contextPressure, ["pressureTokens", "projectedTokens", "contextWindow"]);',
  '    return { ...(Object.keys(tokenUsage).length ? { tokenUsage } : {}), ...(Object.keys(contextPressure).length ? { contextPressure } : {}) };',
  '  } catch { return {}; }',
  '})(),'
].join('\n\t\t\t\t')
const version1 = before.replace(anchor,anchor+'\n\t\t\t\t'+snippet)

// This function is embedded *inside* the AA timeline projection. It consumes
// durable events in order, never calls a model and never changes event.data.
// Keep only the three counters and a replacement slot, even for a long log.
function dshMessageMeter() {
  const count = n => Number.isSafeInteger(n) && n >= 0
  let total = 0, capacity, previous
  return event => {
    const data = event.data
    if (event.type === 'request/context') {
      capacity = count(data.contextWindow) && data.contextWindow > 0 ? data.contextWindow : undefined
      return
    }
    const same = previous && previous.turn === data?.turn && previous.step === data?.step
    if (event.type === 'llm/retry-started') {
      if (same) previous = undefined
      return
    }
    if (event.type !== 'assistant/message' && event.type !== 'assistant/attempt') return
    let sample = event.type === 'assistant/message' ? data.usage : undefined
    if (!sample && Array.isArray(data.stream)) {
      for (let i=data.stream.length-1; i>=0; i--) {
        const r = data.stream[i]
        if (r?.type === 'chunk' && r.chunk?.type === 'usage') {
          sample = r.chunk.usage
          break
        }
      }
    }
    if (!sample) return
    const { inputTokens, outputTokens, cacheReadTokens=0, cacheWriteTokens=0 } = sample
    if (![inputTokens, outputTokens, cacheReadTokens, cacheWriteTokens].every(count)) return
    const used = inputTokens + cacheReadTokens + cacheWriteTokens
    // Reasoning is already included in output. A final event can replace
    // an attempt for the same step unless a retry closed that slot.
    const cost = used + outputTokens
    const next = (total - (same ? previous.cost : 0)) + cost
    if (!count(cost) || !count(next)) return
    previous = { turn: data.turn, step: data.step, cost }
    total = next
    if (event.type !== 'assistant/message' || !count(event.seq)) return
    return { v:1, seq:event.seq, used, ...(capacity ? { size:capacity } : {}), total }
  }
}

// Send the sidecar only on the last text block of a settled response.
// The original projector calculates its normal contentHash afterwards.
// source and item.metadata are filtered out by AA's v2 connector.
function insertOnce(code, point, body) {
  if (code.split(point).length !== 2) throw Error('Unexpected timeline projector. No changes made.')
  return code.replace(point, () => point + '\n' + body)
}
const start = 'function createProjection(externalId, platformId, fingerprint = false) {'
const advance = 'if (!transient) throughSeq = Number(event.seq);'
const output = 'const item = block(value, key, i, event, "assistant", event.data.interrupted ? "interrupted" : "done", values?.get(i)?.seq);'
let after = insertOnce(version1, start,
  '\t// DSH Remote: AA usage v2 (outbound timeline only)\n\tconst readDSHUsage = (' + dshMessageMeter.toString().replace(/\r\n/g,'\n') + ')();')
after = insertOnce(after, advance, [
  '\t\tlet dshUsage, dshTextIndex = -1;',
  '\t\tif (!transient) try {',
  '\t\t\tdshUsage = readDSHUsage(event);',
  '\t\t\tif (dshUsage) dshTextIndex = event.data.message.content.findLastIndex(b => b.type === "text");',
  '\t\t} catch { dshUsage = undefined; }'
].join('\n'))
after = insertOnce(after, output,
  '\t\t\t\tif (dshUsage && i === dshTextIndex && item?.type === "message") item.content = { ...item.content, dshUsage };')
if (![before, version1, after].includes(current)) throw Error('The bridge was changed after backup. Refusing to overwrite it.')
const next = mode === '--restore' ? before : after
const check = spawnSync(process.execPath, ['--input-type=module','--check'], { input:next,encoding:'utf8' })
if (check.status !== 0) throw Error('Syntax check failed. No changes made.')
if (mode === '--check') {
  console.log(current === after ? 'Installed v2 (timeline + state)' : current === version1 ? 'Installed v1 (state only)' : 'Compatible. No changes made.')
} else if (current === next) {
  console.log('Already in requested state.')
} else {
  if (!existsSync(backup)) writeFileSync(backup,before,{flag:'wx'})
  // Replacing the directory entry avoids editing a shared pnpm hard link in-place.
  const temp = target + '.dsh-usage-' + process.pid
  writeFileSync(temp,next,{flag:'wx'})
  try {
    if (readFileSync(target,'utf8') !== current) throw Error('Bridge changed during update.')
    renameSync(temp,target)
  } finally { if (existsSync(temp)) unlinkSync(temp) }
  console.log('Restart DeepSeek Harness to apply the change. Backup: ' + backup)
}
