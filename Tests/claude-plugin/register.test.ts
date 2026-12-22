import { expect, mock, test } from 'claude-code/testing'

const FOLDER = '/Users/me/Library/Application Support/Notchly'
const LIMITS = [
  { kind: 'five_hour', percentUsed: 7.5, resetsAt: '2026-12-22T23:20:00.000Z' },
  { kind: 'seven_day', percentUsed: 45 },
  { kind: 'spend_limit', percentUsed: 3 },
]

test('the limits reach Notchly after an answer', async ($, on) => {
  const files = new Map<string, string>()
  mock.env(on, { HOME: '/Users/me' })
  on('fs.exists', (_, e) => ({ value: e.path === FOLDER }))
  on('fs.write', (_, e) => (files.set(e.path, String(e.text)), { value: undefined }))
  on('fs.rename', (_, e) => (files.set(e.to, files.get(e.from) ?? ''), files.delete(e.from), { value: undefined }))
  on('session.measure', (_, e) => ({ changed: e.changed }))

  await $.session.measure({ context: { window: 1 }, rateLimits: LIMITS, changed: ['rateLimits'] })
  expect([...files.keys()]).toEqual([`${FOLDER}/claude-limits.json`])
  expect(JSON.parse(files.get(`${FOLDER}/claude-limits.json`) ?? '')).toEqual({
    five_hour: { used_percentage: 7.5, resets_at: 1797981600 },
    seven_day: { used_percentage: 45 },
  })

  files.clear()
  await $.session.measure({ context: { window: 1 }, rateLimits: LIMITS, changed: ['cost'] })
  await $.session.measure({ context: { window: 1 }, rateLimits: [], changed: ['rateLimits'] })
  expect(files.size).toBe(0)
})

test('without Notchly nothing is written', async ($, on) => {
  let writes = 0
  mock.env(on, { HOME: '/Users/me' })
  on('fs.exists', () => ({ value: false }))
  on('fs.write', () => (writes++, { value: undefined }))
  on('session.measure', (_, e) => ({ changed: e.changed }))
  await $.session.measure({ context: { window: 1 }, rateLimits: LIMITS, changed: ['rateLimits'] })
  expect(writes).toBe(0)
})
