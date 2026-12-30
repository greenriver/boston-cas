import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'

const repoRoot = resolve(import.meta.dirname, '../../..')

export function loadLegacyScript(pathFromRepoRoot) {
  const source = readFileSync(resolve(repoRoot, pathFromRepoRoot), 'utf8')
  // Indirect eval runs the script at global scope, as a script tag would.
  ;(0, eval)(source)
}
