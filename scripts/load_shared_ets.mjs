import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'

// Node 26 strips types but no longer transforms enums. Keep explicit string values from the source.
export function stringEnums(source) {
  return source.replace(/enum (\w+) \{([^}]+)\}/g, (_, name, body) =>
    'const ' + name + ' = {' + body.replace(/^(\s*\w+)\s*=/gm, '$1:') + '}')
}

// Execute the actual shared ArkTS classes. Inject only the imports used by each offline fixture.
export function loadShared(path, imports = {}) {
  const source = readFileSync(new URL('../shared/src/main/ets/' + path + '.ets', import.meta.url), 'utf8')
  const js = stripTypeScriptTypes(stringEnums(source).replace(/^import\s+\{[^}]*\}\s+from\s+['"][^'"]+['"];?/gm, '')
    .replace(/@Concurrent\s*|@ObservedV2\s*|@Trace\s*/g, ''))
  const names = [...js.matchAll(/^export (?:class|const|function|let|var) (\w+)/gm)].map(m => m[1])
  return Function(...Object.keys(imports), '"use strict";\n' + js.replace(/^export /gm, '') +
    '\nreturn {' + names.join(',') + '}\n//# sourceURL=' + path + '.ets')(...Object.values(imports))
}
