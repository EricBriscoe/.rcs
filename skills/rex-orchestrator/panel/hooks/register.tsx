import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register, Timer } from 'claude-code'

import type { History, Snapshot } from '../types'
import { ago, AWAY_MS, briefing, checkIn, track, whileAway } from './history'
import { ownerOf, parse, rowOf, textsOf } from './ledger'
import type { Entry, Line, Question } from './ledger'
import { follow as followTurns, short, turnOf } from './turns'

// `rows` is for a narrow terminal, where the panel sits above the prompt.
const PANE = { id: 'asks', title: 'Asks', rows: 40 }
const POLL_MS = 3000
const OLD_MINUTES = 120
const DAY_MS = 86_400_000

const snapshot = atom(
  { plugin: 'orchestrator-panel', key: 'snapshot' } as const,
  { path: '', writtenAt: 0, minutesOld: 0 },
  { shape: 'snapshot-1' },
)
const history = atom({ plugin: 'orchestrator-panel', key: 'history' } as const, null, { shape: 'history-1' })
const turns = atom({ plugin: 'orchestrator-panel', key: 'turns' } as const, null, { shape: 'turns-1' })
const opened = atom({ plugin: 'orchestrator-panel', key: 'opened' } as const, {}, { shape: 'opened-1' })
const sent = atom({ plugin: 'orchestrator-panel', key: 'sent' } as const, {}, { shape: 'sent-1' })

/** Cut at a word, or undefined when it already fits. */
const clip = (text: string, room: number) =>
  text.length <= room ? undefined : `${text.slice(0, room).replace(/\s+\S*$/, '')} …`

async function load($: EngineInterface): Promise<Snapshot> {
  const state = (await $.env.get('XDG_STATE_HOME')) || `${await $.env.get('HOME')}/.local/state`
  const path = `${state}/rcs/orchestrator/ledger.md`
  try {
    const { mtimeMs } = await $.fs.stat(path)
    const minutesOld = Math.max(0, Math.floor((await $.clock.now() - mtimeMs) / 60_000))
    return { path, text: await $.fs.read(path), writtenAt: mtimeMs, minutesOld }
  } catch {
    return { path, writtenAt: 0, minutesOld: 0 }
  }
}

/** Changes the history and keeps it for the next session. */
async function remember($: EngineInterface, change: (old: History | null) => History) {
  await update($, history, change)
  const { path } = await read($, snapshot)
  await $.store.set(path, await read($, history))
}

/** Catches the history up with the ledger, and forgets answers to rows that have changed. */
async function follow($: EngineInterface, { text, writtenAt }: Snapshot) {
  if (text === undefined || writtenAt === followedAt) return
  const now = await $.clock.now()
  // One written this moment may be half there: the next poll takes it.
  if (now - writtenAt < 1000) return
  followedAt = writtenAt
  const before = (await read($, history))?.rows ?? {}
  await remember($, old => track(old ?? undefined, textsOf(parse(text)), writtenAt, now))
  const after = (await read($, history))?.rows ?? {}
  await update($, sent, all => Object.fromEntries(Object.entries(all).filter(([row]) =>
    after[row] !== undefined && after[row].hash === before[row]?.hash)))
}

async function watchTurns($: EngineInterface) {
  const argv = ['rex', '--autostart=false', 'do', '--all', `${$.plugin.root}/../tabs.lua`, 'times=true']
  const result = await $.process.run(argv, { timeoutMs: POLL_MS }).catch(() => undefined)
  if (result?.exitCode !== 0) return
  const old = await read($, turns)
  const now = followTurns(old, result.stdout)
  if (JSON.stringify(now) !== JSON.stringify(old)) await update($, turns, () => now)
}

/** Notes that the person is here (they wrote, or used the panel), and after a gap tells the orchestrator. */
async function notePresence($: EngineInterface) {
  const now = await $.clock.now()
  const old = await read($, history)
  if (old === null || now - old.lastCheckIn < 60_000) return
  await remember($, last => checkIn(last ?? old, now))
  const back = whileAway(old, now)
  if (back === undefined || now - old.lastCheckIn < AWAY_MS) return
  await $.session.append({ message: { type: 'user', content: [{ type: 'text', text: briefing(back) }] } })
}

/** Sends the words of a button the person just pressed as their own message. */
async function send($: EngineInterface, row: string, text: string) {
  const submitted = $.prompt.submit({ text, asUser: true, consent: 'Pressed a button in the orchestrator panel' })
  await update($, sent, rows => ({ ...rows, [row]: text }))
  const problem = await submitted.then(result => result.drop, (error: Error) => error.message)
  if (problem === undefined) return
  await unsend($, row)
  $.ui.toast(`Not sent: ${text} (${problem})`)
}

const unsend = ($: EngineInterface, row: string) =>
  update($, sent, ({ [row]: _, ...rows }) => rows)

/** Puts the start of a reply in the prompt, after anything already typed there. */
async function startReply($: EngineInterface, text: string) {
  const { text: draft } = await $.prompt.read()
  if (draft.endsWith(text)) return
  const { isFilled } = await $.prompt.fill({ text: draft === '' ? text : `\n${text}`, mode: 'append' })
  if (!isFilled) $.ui.toast('Close the open question first, then press Reply again.')
}

let block: string | undefined
let timer: Timer | undefined
let followedAt: number | undefined

// Other Claude tabs load this too, so it starts only where the ledger names
// this tab as the orchestrator, and ends when another tab takes over.
async function refresh($: EngineInterface) {
  if (block === undefined) return
  const now = await load($)
  const owner = now.text === undefined ? undefined : ownerOf(now.text)
  if (timer === undefined) {
    if (owner !== block) return
    timer = $.clock.every(POLL_MS, () => void refresh($))
    await update($, snapshot, () => now)
    const kept = await $.store.get(now.path) as History | undefined
    if (kept !== undefined) await update($, history, () => kept)
    await follow($, now)
    await watchTurns($)
    await $.command.register({
      name: 'asks',
      description: 'Open the panel of questions, running work and finished work',
    })
    void $.ui.open(PANE)
    return
  }
  if (owner !== undefined && owner !== block) {
    timer.cancel()
    timer = undefined
    await $.ui.close({ id: PANE.id })
    return
  }
  const before = await read($, snapshot)
  if (now.text !== before.text || now.minutesOld !== before.minutesOld) {
    await update($, snapshot, () => now)
  }
  await follow($, now)
  await watchTurns($)
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    if (e.isInteractive) {
      block = await $.env.get('REX_BLOCK')
      await refresh($)
    }
    return next(e)
  })

  on('turn.complete', async ($, e, next) => {
    if (timer === undefined) await refresh($)
    return next(e)
  })

  on('command.run', { command: 'asks' }, async $ => {
    if (timer === undefined) return { text: 'Another tab is the orchestrator now.' }
    await notePresence($)
    await $.ui.open(PANE)
    return {}
  })

  on('ui.press', { component: 'Pane' }, async ($, e, next) => {
    await notePresence($)
    return next(e)
  })

  on('ui.scroll', { component: 'Pane' }, async ($, e, next) => {
    if (e.origin.kind === 'person') await notePresence($)
    return next(e)
  })

  // Watchers, schedules and other agents write here too: only the person counts.
  on('prompt.submit', async ($, e, next) => {
    const isPerson = e.origin.kind === 'composer' || e.origin.kind === 'bridge'
    if (timer !== undefined && isPerson) await notePresence($)
    return next(e)
  })

  on('ui.render', { component: 'Pane', requestId: PANE.id }, async ($, e) => {
    const { Box, Button, Text } = $.ui.resolve(e)
    const { path, text, writtenAt, minutesOld } = await read($, snapshot)
    if (text === undefined) {
      return <Text color="error">No ledger found at {path}. Ask the orchestrator to write it again.</Text>
    }
    const openRows = await read($, opened)
    const sentRows = await read($, sent)
    const allTurns = await read($, turns)
    const { questions, running, done, rest } = parse(text)
    const width = e.props.bodyColumns
    const now = await $.clock.now()
    const seen = await read($, history)
    const back = seen === null ? undefined : whileAway(seen, now)
    const changes = Object.keys(back?.news ?? {}).length

    /** How long ago, or "over" that for what was there before watching began. */
    const since = (time: number) => `${time === seen?.begun ? 'over ' : ''}${ago(now - time)}`

    const age = (key: string) => {
      const row = seen?.rows[key]
      const news = back?.news[key]
      if (row === undefined) return undefined
      if (news !== undefined) return <Text color="suggestion"> · {news}, {since(row.changed)} ago</Text>
      // At first every row is as old as the watching, which says nothing until it is long.
      if (row.changed === seen?.begun && now - row.changed < DAY_MS) return undefined
      if (key.startsWith('done ')) return <Text dimColor> · {since(row.changed)} ago</Text>
      return now - row.changed >= AWAY_MS && <Text dimColor> · no news for {since(row.changed)}</Text>
    }

    const heading = (title: string, count: number, color: string) => (
      <Text bold color={color}>{title} ({count})</Text>
    )

    const question = (one: Question, index: number) => {
      const { number, ask, rec, blocks } = one
      const row = rowOf('question', one)
      const asked = seen?.rows[row]
      const news = back?.news[row]
      const notes = [
        ...(asked !== undefined && (asked.since !== seen?.begun || now - asked.since >= AWAY_MS) ? [`Waiting ${since(asked.since)}`] : []),
        ...(blocks !== undefined ? [`Blocking: ${blocks}`] : []),
      ]
      // Yes takes the suggestion, so without one there is nothing to say yes to.
      const yes = /only (?:the user|you) can/i.test(ask) ? 'done' : rec !== undefined ? 'yes' : undefined
      return (
        <Box flexDirection="column">
          <Text wrap="wrap">{number !== undefined && <Text bold>{number}. </Text>}{ask.replace('only the user can', 'only you can')}</Text>
          {rec !== undefined && <Text wrap="wrap"><Text bold>Suggested: </Text>{rec}</Text>}
          {(notes.length > 0 || news !== undefined) && (
            <Text wrap="wrap">
              {news !== undefined && <Text color="suggestion">{news === 'new' ? 'New' : 'Changed'}{notes.length > 0 && ' · '}</Text>}
              <Text dimColor>{notes.join(' · ')}</Text>
            </Text>
          )}
          {sentRows[row] !== undefined ? (
            <Box columnGap={1} flexWrap="wrap">
              <Text color="success">Sent: {sentRows[row]}</Text>
              <Button key={`again:${index}`} dimColor onPress={() => unsend($, row)}>Send another answer</Button>
            </Box>
          ) : (
            <Box columnGap={1}>
              {number !== undefined && yes !== undefined && (
                <Button key={`yes:${index}`} variant="primary" onPress={() => void send($, row, `${number} ${yes}`)}>
                  {yes === 'yes' ? 'Yes' : 'Done'}
                </Button>
              )}
              {number !== undefined && (
                <Button key={`later:${index}`} onPress={() => void send($, row, `${number} later`)}>Later</Button>
              )}
              <Button
                key={`reply:${index}`}
                onPress={() => startReply($, number !== undefined ? `${number} ` : `About "${clip(ask, 60) ?? ask}": `)}
              >
                Reply…
              </Button>
            </Box>
          )}
        </Box>
      )
    }

    const entry = (kind: 'done' | 'running') => (one: Entry, index: number) => {
      const { name, lines } = one
      const row = rowOf(kind, one)
      const isOpen = openRows[row] ?? false
      const find = (label: string) => lines.findLast(line => line.label === label)?.text
      const summary = find('Result') ?? find('Now') ?? lines.at(-1)?.text ?? ''
      const hasNoTab = /^none\b/i.test(find('Tabs') ?? '')
      const turn = kind === 'running' ? turnOf(allTurns, find('Tabs') ?? '') : undefined
      const isShown = (line: Line) => line.label !== 'Tabs' || !/^(?:block:\S+\s*)+$/.test(line.text)
      const rank = ({ label }: Line) => ['Goal', 'Result', 'Now'].indexOf(label ?? '') + 1 || 9
      const waits = questions.filter(one => one.blocks?.toLowerCase().includes(name.toLowerCase()))
      return (
        <Box flexDirection="column">
          <Button
            key={`${kind}:${index}`}
            plain
            onPress={() => update($, opened, rows => ({ ...rows, [row]: !isOpen }))}
          >
            {isOpen ? '▾' : '▸'} <Text bold>{name}</Text>{hasNoTab && <Text dimColor> · no tab open</Text>}
            {turn !== undefined && (
              <Text dimColor> · {turn.isWorking ? `working ${short(now - turn.since, turn.isExact)}` : `stopped ${short(now - turn.since, true)} ago`}</Text>
            )}
            {age(row)}
          </Button>
          <Box flexDirection="column" paddingLeft={2}>
            {waits.length > 0 && (
              <Text color="warning">Waits on you: {waits.map(one => one.number ?? 'see above').join(', ')}</Text>
            )}
            {!isOpen && <Text wrap="wrap">{clip(summary, (width - 6) * 2) ?? summary}</Text>}
            {isOpen && lines.filter(isShown).sort((a, b) => rank(a) - rank(b)).map(line => (
              <Text wrap="wrap">
                {line.label !== undefined && <Text bold>{line.label}: </Text>}{line.text}
              </Text>
            ))}
            {isOpen && turn?.last !== undefined && <Text><Text bold>Last turn: </Text>{short(turn.last.ms, turn.last.isExact)}</Text>}
            {kind === 'done' && (sentRows[row] !== undefined ? <Text color="success">Sent: {sentRows[row]}</Text> : (
              <Button key={`check:${index}`} onPress={() => void send($, row, `Reviewed: ${name}`)}>Check off</Button>
            ))}
          </Box>
        </Box>
      )
    }

    return (
      <Box flexDirection="column" rowGap={e.props.placement === 'dock' ? 1 : 0}>
        <Text wrap="wrap">
          {String(questions.length)} need you · {String(done.length)} to review · {String(running.length)} running{' '}
          <Text dimColor>· updated {ago(now - writtenAt)} ago</Text>
        </Text>
        {back !== undefined && (
          <Text wrap="wrap" color={changes > 0 ? 'suggestion' : undefined} dimColor={changes === 0}>
            {changes === 0 ? 'Nothing' : String(changes)} changed {back.away === now - (seen?.lastCheckIn ?? now)
              ? `since you were last here, ${ago(back.away)} ago` : `while you were away (${ago(back.away)})`}
          </Text>
        )}
        {minutesOld >= OLD_MINUTES && (
          <Text color="warning" wrap="wrap">
            The orchestrator last wrote its ledger {ago(now - writtenAt)} ago, so this may be out of date.
          </Text>
        )}
        <Box flexDirection="column" rowGap={1} overflowY="scroll">
          {heading('Needs you', questions.length, 'warning')}
          {questions.length === 0 ? <Text dimColor>Nothing right now.</Text> : questions.map(question)}
          {done.length > 0 && heading('Done, to review', done.length, 'success')}
          {done.map(entry('done'))}
          {heading('Running', running.length, 'suggestion')}
          {running.map(entry('running'))}
          {rest.map(({ title, items }, index) => {
            const row = `rest:${title}`
            const isOpen = openRows[row] ?? false
            return (
              <Box flexDirection="column">
                <Button
                  key={`rest:${index}`}
                  plain
                  dimColor
                  onPress={() => update($, opened, rows => ({ ...rows, [row]: !isOpen }))}
                >
                  {isOpen ? '▾' : '▸'} {title} ({String(items.length)})
                </Button>
                {isOpen && items.map(item => <Text wrap="wrap">- {item}</Text>)}
              </Box>
            )
          })}
        </Box>
        {e.props.placement === 'dock' && (
          <Text dimColor wrap="wrap">
            {e.props.isFocused ? 'tab moves · enter presses · esc back to the chat' : 'ctrl+x tab for keys · /asks reopens this'}
          </Text>
        )}
      </Box>
    )
  })
}
