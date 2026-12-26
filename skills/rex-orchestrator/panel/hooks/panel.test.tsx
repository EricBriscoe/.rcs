import type { On } from 'claude-code'
import { expect, mock, test } from 'claude-code/testing'

import { ownerOf, parse } from './ledger'

const LEDGER = `Orchestrator: block:me
Last briefing: 2026-12-25 14:52

## Needs you
57. Seedbox: delete the six? Rec: yes, because they were never watched.
  They hold 80 GB. Blocks: Seedbox plays
58. App Store, only the user can: click Submit. Blocks: App release
- Which color should the button be?

## Outcomes
### Seedbox plays
- Goal: serve more plays. Done when: the hit rate is read again.
- Tabs: block:01
- Decided: 2026-12-25, keep the farm.
- Now: ${'deleting the six, then merging the farm. '.repeat(12)}END OF NOW
### App release

A paragraph with no label.

## Done
### Playing cards
- Result: live, checked on light and dark artwork.
- Disk survey: 40 GB can go

## Later
- Shadows stay off after slow frames.
`

const pane = (surface: 'terminal' | 'desktop') => ({
  plugin: 'orchestrator-panel',
  component: 'Pane',
  requestId: 'asks',
  surface,
  props: {
    title: 'Asks',
    isFocused: false,
    bodyColumns: 50,
    placement: 'dock',
    scroll: { offset: 0, bodyRows: 40 },
    view: {},
  },
} as const)

test('reads every shape of entry', async () => {
  const { questions, running, done, rest } = parse(LEDGER)
  expect(questions).toEqual([
    {
      number: '57',
      ask: 'Seedbox: delete the six?',
      rec: 'yes, because they were never watched. They hold 80 GB.',
      blocks: 'Seedbox plays',
    },
    { number: '58', ask: 'App Store, only the user can: click Submit.', blocks: 'App release' },
    { number: undefined, ask: 'Which color should the button be?' },
  ])
  expect(running.map(one => one.name)).toEqual(['Seedbox plays', 'App release'])
  expect(running[0]?.lines.map(line => line.label)).toEqual(['Goal', 'Tabs', 'Decided', 'Now'])
  expect(running[1]?.lines).toEqual([{ text: 'A paragraph with no label.' }])
  expect(done[0]?.lines).toEqual([
    { label: 'Result', text: 'live, checked on light and dark artwork.' },
    { label: 'Disk survey', text: '40 GB can go' },
  ])
  expect(rest.map(one => one.title)).toEqual(['Notes', 'Later'])
  expect(ownerOf(LEDGER)).toBe('block:me')
})

test('keeps odd entries and never throws', async () => {
  const odd = parse('## Needs you\n**7.** Bold?\n8) Paren?\n- [ ] 9. Box?\n3 machines are stuck\n\n### 10. Heading?\n\n## Done\n- Cards: live\n- Just words\n\n## Outcomes\n###\nloose')
  expect(odd.questions.map(one => one.number)).toEqual(['7', '8', '9', '10'])
  expect(odd.questions[2]?.ask).toBe('Box? 3 machines are stuck')
  expect(odd.done).toEqual([{ name: 'Cards', lines: [{ text: 'live' }] }, { name: 'Just words', lines: [] }])
  expect(odd.running).toEqual([{ name: 'No name', lines: [{ text: 'loose' }] }])
  expect(parse('## Needs you\n1. A? Rec: yes. Rec: soon').questions[0]?.rec).toBe('yes. soon')
  expect(parse('## Needs you\n- none\n').questions).toEqual([])
  expect(parse('')).toEqual({ questions: [], running: [], done: [], rest: [] })
})

const HOUR = 3_600_000

function engine(on: On, block: string, file: { text?: string; at?: number; tabs?: string }, stored: Record<string, unknown> = {}) {
  const seen = { opened: 0, closed: 0, submitted: [] as unknown[], filled: [] as string[], notes: [] as unknown[] }
  mock.env(on, { HOME: '/home', REX_BLOCK: block })
  mock.store(on, stored)
  const clock = mock.clock(on, { now: HOUR * 100 })
  on('fs.stat', () => {
    if (file.text === undefined) throw new Error('ENOENT')
    return { value: { kind: 'file', size: 1, mtimeMs: file.at ?? 0, isLink: false } }
  })
  on('fs.read', () => ({ value: file.text ?? '' }))
  on('process.run', () => ({
    value: { exitCode: 0, stdout: file.tabs ?? '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false },
  }))
  on('command.register', () => ({ value: { command: 'asks' } }))
  on('ui.open', () => {
    seen.opened++
    return { value: { isPlaced: true } }
  })
  on('ui.close', () => {
    seen.closed++
    return { value: undefined }
  })
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('turn.complete', () => ({ text: '' }))
  on('prompt.submit', (_, e) => {
    seen.submitted.push(e.text)
    return { text: e.text }
  })
  on('session.append', (_, e, next) => {
    seen.notes.push(...e.message.content)
    return next(e)
  })
  on('prompt.read', () => ({ value: { text: '', cursor: 0 } }))
  on('prompt.fill', (_, e) => {
    seen.filled.push(e.text)
    return { isFilled: true, text: e.text, cursor: 0 }
  })
  return { seen, clock }
}

const START = { cwd: '/', surface: 'terminal', isInteractive: true } as const

test('opens only in the tab the ledger names, and leaves when another takes over', async ($, on) => {
  const file = { text: LEDGER }
  const { seen, clock } = engine(on, 'block:me', file)
  await $.session.start(START)
  expect(seen.opened).toBe(1)
  file.text = LEDGER.replace('block:me', 'block:other')
  await clock.advance(3000)
  expect(seen.closed).toBe(1)
})

test('stays out of every other tab', async ($, on) => {
  const { seen } = engine(on, 'block:other', { text: LEDGER })
  await $.session.start(START)
  expect(seen.opened).toBe(0)
})

test('answers go out only on a press', async ($, on) => {
  const file: { text: string; at?: number } = { text: LEDGER }
  const { seen, clock } = engine(on, 'block:me', file)
  await $.session.start(START)
  for (const surface of ['terminal', 'desktop'] as const) {
    const ui = await $.ui.mount(pane(surface))
    await clock.advance(60_000)
    expect(seen.submitted).toEqual([])

    await ui.press({ key: 'yes:0' })
    await ui.press({ key: 'later:1' })
    await ui.press({ key: 'check:0' })
    expect(seen.submitted).toEqual(['57 yes', '58 later', 'Reviewed: Playing cards'])
    expect(await ui.find({ key: 'yes:0' })).toBeUndefined()
    await ui.press({ key: 'reply:2' })
    expect(seen.filled).toEqual(['About "Which color should the button be?": '])

    await ui.press({ key: 'again:1' })
    await ui.press({ key: 'yes:1' })
    expect(seen.submitted.at(-1)).toBe('58 done')

    file.text = LEDGER.replace(/^5[78]\..*\n/gm, '').replace('### Playing cards', '### Other')
    file.at = clock.now()
    await clock.advance(3000)
    file.text = LEDGER
    file.at = clock.now()
    await clock.advance(3000)
    expect(await ui.find({ key: 'yes:0' })).toBeDefined()
    expect(await ui.find({ key: 'check:0' })).toBeDefined()
    seen.submitted.length = 0
    seen.filled.length = 0
    await ui.unmount()
  }
})

test('offers Yes only where there is a suggestion', async ($, on) => {
  engine(on, 'block:me', { text: 'Orchestrator: block:me\n## Needs you\n1. Red or blue?\n2. Red? Rec: yes' })
  await $.session.start(START)
  const ui = await $.ui.mount(pane('terminal'))
  expect(await ui.find({ key: 'yes:0' })).toBeUndefined()
  expect(await ui.find({ key: 'later:0' })).toBeDefined()
  expect(await ui.find({ key: 'yes:1' })).toBeDefined()
  await ui.unmount()
})

test('a long line opens on demand', async ($, on) => {
  engine(on, 'block:me', { text: LEDGER })
  await $.session.start(START)
  const ui = await $.ui.mount(pane('terminal'))
  expect(await ui.find({ type: 'Text', text: /END OF NOW/ })).toBeUndefined()
  await ui.press({ key: 'running:0' })
  expect(await ui.find({ type: 'Text', text: /END OF NOW/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /keep the farm/ })).toBeDefined()
  await ui.unmount()
})

test('says when the ledger is gone', async ($, on) => {
  const file: { text?: string } = { text: LEDGER }
  const { clock } = engine(on, 'block:me', file)
  await $.session.start(START)
  const ui = await $.ui.mount(pane('terminal'))
  file.text = undefined
  await clock.advance(3000)
  expect(await ui.find({ type: 'Text', text: /No ledger found/ })).toBeDefined()
  await ui.unmount()
})

test('ages and changes count from the last check-in, across restarts', async ($, on) => {
  const file: { text: string; at?: number } = { text: LEDGER }
  const { seen, clock } = engine(on, 'block:me', file)
  const typed = (text: string, kind: 'composer' | 'task-notification') =>
    $.prompt.submit({ text, wait: false, origin: { kind } })
  await $.session.start(START)
  const ui = await $.ui.mount(pane('terminal'))
  expect(await ui.find({ type: 'Text', text: /since you were last here/ })).toBeUndefined()

  await clock.advance(2 * HOUR)
  file.text = LEDGER.replace('A paragraph', 'New words').replace('- Which', '60. Ship it? Rec: yes\n- Which')
  file.at = clock.now()
  await clock.advance(HOUR)
  await typed('a tab stopped', 'task-notification')
  expect(seen.notes).toEqual([])
  expect(await ui.find({ type: 'Text', text: /^2 changed since you were last here, 3 h ago$/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /· changed, 1 h ago/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /^Waiting over 3 h · Blocking: Seedbox plays$/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /^New · Waiting 1 h$/ })).toBeDefined()

  // Using the panel counts. What changes from then on is no news, and a new number keeps the age.
  await ui.press({ key: 'running:0' })
  file.text = file.text.replace('Which', '61. Which').replace('keep the farm', 'drop the farm')
  file.at = clock.now()
  await clock.advance(3000)
  expect(await ui.find({ type: 'Text', text: /^2 changed while you were away \(3 h\)$/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /^Waiting over 3 h$/ })).toBeDefined()
  await typed('hello', 'composer')
  expect(seen.notes).toEqual([{ type: 'text', text:
    '[Orchestrator panel, automatic note, not the user\'s words] The user is back after 3 h away. Ledger rows that changed meanwhile: "question 60" (new), "running App release" (changed).',
  }])
  await ui.unmount()
})

test('keeps the ages for the next session', async ($, on) => {
  const at = HOUR * 100
  const history = { begun: 1, rows: {}, lastCheckIn: at - 5 * HOUR }
  engine(on, 'block:me', { text: LEDGER, at: at - HOUR }, { '/home/.local/state/rcs/orchestrator/ledger.md': history })
  await $.session.start(START)
  const ui = await $.ui.mount(pane('terminal'))
  expect(await ui.find({ type: 'Text', text: /changed since you were last here, 5 h ago$/ })).toBeDefined()
  await ui.unmount()
})

test('shows how long each agent has been working, or stopped', async ($, on) => {
  const at = HOUR * 100 / 1000
  const file = {
    text: LEDGER.replace('Tabs: block:01', 'Tabs: block:01, block:02').replace('A paragraph', '- Tabs: none, closed; was block:09\n\nA paragraph'),
    tabs: `listening\nblock:01 working ${at - 600}\nblock:02 stopped ${at - 60}\n`,
  }
  const { clock } = engine(on, 'block:me', file)
  await $.session.start(START)
  const ui = await $.ui.mount(pane('terminal'))
  const shows = async (text: RegExp) => expect(await ui.find({ type: 'Text', text })).toBeDefined()
  await shows(/^ · working over 10m$/)
  expect(await ui.find({ type: 'Text', text: /stopped/ })).toBeUndefined()

  file.tabs = `block:01 stopped ${at}\nblock:02 stopped ${at - 60}\n`
  await clock.advance(5 * 60_000)
  await shows(/^ · stopped 5m ago$/)
  await ui.press({ key: 'running:0' })
  await shows(/^Last turn: over 10m$/)

  // Later reports in the same turn don't restart it.
  file.tabs = `block:01 stopped ${at}\nblock:02 working ${at + 300}\n`
  await clock.advance(3000)
  file.tabs = `block:01 stopped ${at}\nblock:02 working ${at + 3000}\n`
  await clock.advance(2 * HOUR)
  await shows(/^ · working 2h$/)
  file.tabs = `block:01 stopped ${at}\nblock:02 stopped ${at + 7500}\n`
  await clock.advance(3000)
  await shows(/^Last turn: 2h$/)

  file.tabs = ''
  await clock.advance(3000)
  expect(await ui.find({ type: 'Text', text: /working|stopped/ })).toBeUndefined()
  await ui.unmount()
})
