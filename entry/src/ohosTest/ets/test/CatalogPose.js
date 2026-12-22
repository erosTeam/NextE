// Test-only, installed after checking the synthetic scope. The ArkUI V2
// generated class has no public relayout observer. Keep wrappers synchronous,
// preserve receivers, and remove them even on assertion failures.
export function observePose(canvas, state, scope, start, events) {
  const keys = [scope + ':87000000', scope + ':87000001']
  const mods = keys.map(key => state.modifierFor(key))
  const restore = []
  function wrap(target, name, observer) {
    while (target && !Object.prototype.hasOwnProperty.call(target, name)) target = Object.getPrototypeOf(target)
    const descriptor = Object.getOwnPropertyDescriptor(target, name)
    const original = descriptor?.value
    if (typeof original !== 'function') throw Error('unsupported probe')
    const replacement = function (...args) {
      return observer(this, args, () => original.apply(this, args))
    }
    Object.defineProperty(target, name, { ...descriptor, value: replacement })
    restore.push(() => Object.defineProperty(target, name, descriptor))
  }
  function log(code, ...values) {
    if (events.length >= 6 * 128) throw Error('overflow')
    events.push(code, Date.now() - start, ...values)
  }
  function pose(code) {
    log(code, ...mods.flatMap(m => [Number(m.state.active), Math.round(m.state.x * 100)]))
  }
  const close = () => { while (restore.length) restore.pop()() }
  try {
    if (!mods.every(m => m.state && m.kind === 'item')) throw Error('unsupported modifier')
    wrap(canvas.prototype, 'relayout', (owner, args, run) => {
      if (owner.scope !== scope) return run()
      const flags = Number(owner.active) + 2 * Number(owner.allowReorder()) +
        4 * Number(owner.moving) + 8 * Number(args[0]) + 16 * Number(owner.mode === owner.feed.mode) +
        32 * Number(owner.mounted && owner.cells.length > 0) + 64 * Number(owner.reorder === state)
      log(1, owner.lastPopulation, owner.populationVersion(), flags, owner.feed.revision)
      const result = run()
      log(2, owner.lastPopulation, owner.populationVersion(), flags, owner.feed.revision)
      return result
    })
    wrap(Object.getPrototypeOf(state), 'prepare', (owner, args, run) => {
      const [,before,after] = args
      if (!keys.some(k => after.has(k))) return run()
      log(3, ...keys.flatMap(k => [before,after].map(m => Math.round((m.get(k)?.x ?? -1) * 100))))
      const play = run()
      pose(4)
      return () => { pose(5); play(); pose(6) }
    })
    wrap(Object.getPrototypeOf(mods[0]), 'applyNormalAttribute', (mod, args, run) => {
      const result = run()
      const i = mods.indexOf(mod)
      if (i >= 0) {
        const p = mod.state
        log(7+i, Number(p.active), p.active ? Math.round(p.x * 100) : 0, 0, 0)
      }
      return result
    })
    pose(9)
    return close
  } catch (e) { close(); throw e }
}

export function controlPose(state, scope) {
  return state.modifierFor(scope + ':87000001').state
}
