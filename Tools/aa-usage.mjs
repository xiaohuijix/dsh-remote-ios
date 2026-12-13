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
if (before.includes(marker)) throw Error('Cannot find an unmodified backup.')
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
const after = before.replace(anchor,anchor+'\n\t\t\t\t'+snippet)
if (current !== before && current !== after) throw Error('The bridge was changed after backup. Refusing to overwrite it.')
const next = mode === '--restore' ? before : after
const check = spawnSync(process.execPath, ['--input-type=module','--check'], { input:next,encoding:'utf8' })
if (check.status !== 0) throw Error('Syntax check failed. No changes made.')
if (mode === '--check') {
  console.log(current === after ? 'Installed' : 'Compatible. No changes made.')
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
