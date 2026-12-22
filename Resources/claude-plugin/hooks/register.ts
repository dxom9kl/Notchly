import type { EngineInterface, Register, SessionRateLimit } from 'claude-code'

/** Notchly reads the limits of Claude from this folder. Without Notchly it doesn't exist. */
const FOLDER = 'Library/Application Support/Notchly'
const KINDS = ['five_hour', 'seven_day']

/** Writes the used share and the time of the reset, in the form of Claude Code's status line. Nothing else is read or kept. */
async function tell($: EngineInterface, limits: readonly SessionRateLimit[]) {
  const known = limits.filter(limit => KINDS.includes(limit.kind))
  const folder = `${await $.env.get('HOME')}/${FOLDER}`

  if (known.length === 0 || !(await $.fs.exists(folder))) return

  const report = Object.fromEntries(
    known.map(({ kind, percentUsed, resetsAt }) => [
      kind,
      { used_percentage: percentUsed, ...(resetsAt ? { resets_at: Math.round(Date.parse(resetsAt) / 1000) } : {}) },
    ]),
  )
  const part = `${folder}/claude-limits.json.${crypto.randomUUID()}`

  // Notchly must never find half a file.
  await $.fs.write(part, JSON.stringify(report))
  await $.fs.rename(part, `${folder}/claude-limits.json`)
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const started = await next(e)
    await tell($, (await $.session.usage()).rateLimits)
    return started
  })

  // After every answer whose limits differ from the last ones.
  on('session.measure', async ($, e, next) => {
    const measured = await next(e)
    if (e.changed.includes('rateLimits')) await tell($, e.rateLimits)
    return measured
  })
}
