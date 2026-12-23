import type { On } from 'claude-code'
import { expect, mock, test } from 'claude-code/testing'

const FOLDER = '/Users/me/Library/Application Support/Notchly/claude-sessions'
const FILE = `${FOLDER}/b7f0e2a4.json`
const START = Date.UTC(2026, 11, 23, 12, 0, 0)

/** A Mac with Notchly, a session of Claude Code in Ghostty and files in memory. */
function mac(on: On, notchly = true, id = () => 'b7f0e2a4') {
  const files = new Map<string, string>()
  mock.env(on, { HOME: '/Users/me', __CFBundleIdentifier: 'com.mitchellh.ghostty', TERM_PROGRAM: 'ghostty' })
  const clock = mock.clock(on, { now: START })
  on('fs.exists', (_, e) => ({ value: (notchly && e.path === FOLDER) || files.has(e.path) }))
  on('fs.write', (_, e) => (files.set(e.path, String(e.text)), { value: undefined }))
  on('fs.rename', (_, e) => (files.set(e.to, files.get(e.from) ?? ''), files.delete(e.from), { value: undefined }))
  on('fs.remove', (_, e) => (files.delete(e.path), { value: undefined }))
  on('session.id', () => ({ value: id() }))
  on('session.root', () => ({ value: '/Users/me/code/notchly' }))
  on('session.usage', () => ({ value: { startedAt: START, context: { window: 200_000 }, rateLimits: [] } }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('session.state', (_, e) => ({ status: e.status }))
  on('turn.complete', () => ({ text: '' }))
  on('session.end', (_, e) => ({ sessionId: e.sessionId }))
  const note = () => (files.has(FILE) ? JSON.parse(files.get(FILE) ?? '') : undefined)
  return { files, clock, note }
}

const turn = (seconds: number, reason: 'answer' | 'aborted' | 'error', agentId?: string) => ({
  answer: 'The tests pass.', durationMs: seconds * 1000, isAborted: reason === 'aborted', turnId: `t-${seconds}`, reason,
  ...(agentId ? { agentId } : {}),
})

test('the notch hears what a session does', async ($, on) => {
  const { files, clock, note } = mac(on)
  await $.session.start({ cwd: '/Users/me/code/notchly/Sources', surface: 'terminal', isInteractive: true })
  expect(note()).toEqual({
    id: 'b7f0e2a4', folder: '/Users/me/code/notchly', state: 'idle',
    app: 'com.mitchellh.ghostty', terminal: 'ghostty', since: START / 1000, seen: START / 1000,
  })

  await clock.advance(5_000)
  await $.session.state({ status: 'busy' })
  expect(note()).toMatchObject({ state: 'working', since: START / 1000 + 5 })

  await clock.advance(20_000)
  await $.session.state({ status: 'waiting', waitingFor: 'permission prompt' })
  expect(note()).toMatchObject({ state: 'waiting', waiting_for: 'permission prompt', since: START / 1000 + 25 })

  await clock.advance(10_000)
  await $.session.state({ status: 'busy' })
  // A subagent finishing is not the end of the turn.
  await $.turn.complete(turn(12, 'answer', 'a1'))
  expect(note()).toMatchObject({ state: 'working' })
  expect(note().waiting_for).toBeUndefined()

  await clock.advance(30_000)
  await $.turn.complete(turn(134, 'answer'))
  await $.session.state({ status: 'idle' })
  expect(note()).toMatchObject({ state: 'done', took: 134, since: START / 1000 + 65, seen: START / 1000 + 65 })

  // Nothing new happens, and the session still says that it is there, once a minute since it started.
  await clock.advance(60_000)
  expect(note()).toMatchObject({ state: 'done', since: START / 1000 + 65, seen: START / 1000 + 120 })

  await $.session.state({ status: 'waiting', waitingFor: 'input needed' })
  expect(note()).toMatchObject({ state: 'waiting', waiting_for: 'input needed' })
  expect(note().took).toBeUndefined()

  await $.session.end({ reason: 'prompt_input_exit', sessionId: 'b7f0e2a4', resume: { id: 'b7f0e2a4' } })
  expect(files.size).toBe(0)
  await clock.advance(120_000)
  expect(files.size).toBe(0)
})

test('a turn that fails or is stopped is no news of success', async ($, on) => {
  const { note } = mac(on)
  await $.session.start({ cwd: '/Users/me/code/notchly', surface: 'terminal', isInteractive: true })
  await $.session.state({ status: 'busy' })
  await $.session.state({ status: 'idle' })
  await $.turn.complete(turn(3, 'error'))
  expect(note()).toMatchObject({ state: 'failed' })
  expect(note().took).toBeUndefined()

  await $.session.state({ status: 'busy' })
  await $.turn.complete(turn(4, 'aborted'))
  await $.session.state({ status: 'idle' })
  expect(note()).toMatchObject({ state: 'idle' })
})

test('without the folder of Notchly nothing is written', async ($, on) => {
  const { files, clock } = mac(on, false)
  await $.session.start({ cwd: '/Users/me/code/notchly', surface: 'terminal', isInteractive: true })
  await $.session.state({ status: 'busy' })
  await $.turn.complete(turn(8, 'answer'))
  await $.session.state({ status: 'idle' })
  await clock.advance(180_000)
  expect(files.size).toBe(0)
})

test('an ended session stays gone, and /clear goes on under the new one', async ($, on) => {
  let id = 'b7f0e2a4'
  const { files, clock, note } = mac(on, true, () => id)
  await $.session.start({ cwd: '/Users/me/code/notchly', surface: 'terminal', isInteractive: true })
  await $.session.state({ status: 'busy' })
  // The last change and the end arrive together.
  await Promise.all([$.session.state({ status: 'idle' }), $.session.end({ reason: 'clear', sessionId: 'b7f0e2a4', resume: { id: 'b7f0e2a4' } })])
  expect(files.size).toBe(0)
  await clock.advance(60_000)
  expect(files.size).toBe(0)

  id = 'c3d9a1f0'
  await $.session.state({ status: 'busy' })
  expect([...files.keys()]).toEqual([`${FOLDER}/c3d9a1f0.json`])
  expect(note()).toBeUndefined()
})

test('a prompt from the command line can start work before the start is through', async ($, on) => {
  const { note } = mac(on)
  await Promise.all([
    $.session.start({ cwd: '/Users/me/code/notchly', surface: 'terminal', isInteractive: false }),
    $.session.state({ status: 'busy' }),
  ])
  expect(note()?.state).toBe('working')
})
