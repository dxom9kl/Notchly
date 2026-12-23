import type { EngineInterface, Register, SessionRateLimit, SessionState, TurnCompleteReason } from 'claude-code'

/** Notchly reads the limits of Claude from this folder. Without Notchly it doesn't exist. */
const FOLDER = 'Library/Application Support/Notchly'
const KINDS = ['five_hour', 'seven_day']
/** Notchly makes this folder while it shows the sessions in the notch. Without it nothing about them is written. */
const SESSIONS = `${FOLDER}/claude-sessions`
/** A session repeats what it does this often, so that Notchly can tell a closed terminal from a quiet one. */
const BEAT = 60_000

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
  await put($, `${folder}/claude-limits.json`, JSON.stringify(report))
}

/** Notchly must never find half a file. */
async function put($: EngineInterface, file: string, text: string) {
  const part = `${file}.${crypto.randomUUID()}`
  await $.fs.write(part, text)
  await $.fs.rename(part, file)
}

/** What this session does, as far as the notch needs to know. */
type Doing = { status: SessionState['status']; waitingFor?: SessionState['waitingFor']; ended?: TurnCompleteReason; took?: number; since: number }

/** A finished answer is news, a stopped or failed one says so, and a session that was never asked anything is just open. */
function state({ status, ended }: Doing) {
  if (status === 'busy') return 'working'
  if (status === 'waiting') return 'waiting'
  if (ended === 'answer') return 'done'
  return ended === 'error' || ended === 'refusal' ? 'failed' : 'idle'
}

/**
 * Writes where the session runs, what it does and which app shows it, so that a click in the notch can bring that app forward.
 * The prompts, the answers and the code stay in Claude.
 */
async function report($: EngineInterface, doing: Doing) {
  const home = await $.env.get('HOME')
  const id = await $.session.id()
  if (id === gone || !(await $.fs.exists(`${home}/${SESSIONS}`))) return
  // macOS tells every program which app started it. Terminals that are started otherwise still name themselves.
  const app = (await $.env.get('__CFBundleIdentifier')) ?? ''
  const terminal = (await $.env.get('TERM_PROGRAM')) ?? ''
  const note = {
    id,
    folder: await $.session.root(),
    state: state(doing),
    ...(doing.status === 'waiting' && doing.waitingFor ? { waiting_for: doing.waitingFor } : {}),
    ...(state(doing) === 'done' && doing.took !== undefined ? { took: doing.took } : {}),
    ...(app ? { app } : {}),
    ...(terminal ? { terminal } : {}),
    since: doing.since,
    seen: Math.round((await $.clock.now()) / 1000),
  }
  await put($, `${home}/${SESSIONS}/${id}.json`, JSON.stringify(note))
}

async function forget($: EngineInterface, id: string) {
  const file = `${await $.env.get('HOME')}/${SESSIONS}/${id}.json`
  if (await $.fs.exists(file)) await $.fs.remove(file)
}

/** What the session does now. A reload of the plugin starts over, and the next change of the session tells it again. */
let doing: Doing = { status: 'idle', since: 0 }
let beat: { cancel: () => void } | undefined
/** The session that has ended. After /clear the process goes on under a new one, but nothing may bring the old one back. */
let gone = ''
let queue: Promise<void> = Promise.resolve()

/** The file is changed by one step after another, so that the end of a session comes after its last change. */
function inTurn(work: () => Promise<void>) {
  // Claude must work on, whatever happens to the file.
  queue = queue.then(work).catch(() => undefined)
  return queue
}

async function change($: EngineInterface, next: Omit<Doing, 'since'>) {
  const now = Math.round((await $.clock.now()) / 1000)
  const same = doing.since > 0 && state({ ...next, since: now }) === state(doing) && next.waitingFor === doing.waitingFor
  doing = { ...next, since: same ? doing.since : now }
  await inTurn(() => report($, doing))
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const started = await next(e)
    gone = ''
    await tell($, (await $.session.usage()).rateLimits)
    // A prompt from the command line can start the first turn before this hook is through.
    if (doing.since === 0) await change($, { status: 'idle' })
    beat?.cancel()
    beat = $.clock.every(BEAT, () => void inTurn(() => report($, doing)))
    return started
  })

  // After every answer whose limits differ from the last ones.
  on('session.measure', async ($, e, next) => {
    const measured = await next(e)
    if (e.changed.includes('rateLimits')) await tell($, e.rateLimits)
    return measured
  })

  on('session.state', async ($, e, next) => {
    const told = await next(e)
    // A new turn starts with a clean slate. Waiting and the end of a turn keep what the turn has done.
    await change($, e.status === 'busy' ? { status: 'busy' } : { ...doing, status: e.status, waitingFor: e.waitingFor })
    return told
  })

  // The answers of subagents are a part of the main turn.
  on('turn.complete', async ($, e, next) => {
    const completed = await next(e)
    if (e.agentId === undefined) await change($, { ...doing, ended: e.reason, took: Math.round(e.durationMs / 1000) })
    return completed
  })

  on('session.end', async ($, e, next) => {
    gone = e.sessionId
    doing = { status: 'idle', since: 0 }
    if (e.reason === 'unload') beat?.cancel()
    await inTurn(() => forget($, e.sessionId))
    return next(e)
  })
}
