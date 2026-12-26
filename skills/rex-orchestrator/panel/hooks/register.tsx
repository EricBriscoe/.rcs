import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register, Timer } from 'claude-code'

import type { Snapshot } from '../types'
import { ownerOf, parse, rowOf } from './ledger'
import type { Entry, Line, Question } from './ledger'

// `rows` is for a narrow terminal, where the panel sits above the prompt.
const PANE = { id: 'asks', title: 'Asks', rows: 40 }
const POLL_MS = 3000
const OLD_MINUTES = 120

const snapshot = atom(
  { plugin: 'orchestrator-panel', key: 'snapshot' } as const,
  { path: '', minutesOld: 0 },
  { shape: 'snapshot-1' },
)
const opened = atom({ plugin: 'orchestrator-panel', key: 'opened' } as const, {}, { shape: 'opened-1' })
const sent = atom({ plugin: 'orchestrator-panel', key: 'sent' } as const, {}, { shape: 'sent-1' })

const ago = (minutes: number) =>
  minutes < 1 ? 'just now'
  : minutes < 60 ? `${minutes} min ago`
  : minutes < 2880 ? `${Math.floor(minutes / 60)} h ago`
  : `${Math.floor(minutes / 1440)} days ago`

/** Cut at a word, or undefined when it already fits. */
const clip = (text: string, room: number) =>
  text.length <= room ? undefined : `${text.slice(0, room).replace(/\s+\S*$/, '')} …`

async function load($: EngineInterface): Promise<Snapshot> {
  const state = (await $.env.get('XDG_STATE_HOME')) || `${await $.env.get('HOME')}/.local/state`
  const path = `${state}/rcs/orchestrator/ledger.md`
  try {
    const { mtimeMs } = await $.fs.stat(path)
    const minutesOld = Math.max(0, Math.floor((Date.now() - mtimeMs) / 60_000))
    return { path, text: await $.fs.read(path), minutesOld }
  } catch {
    return { path, minutesOld: 0 }
  }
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
  if (now.text !== undefined && now.text !== before.text) {
    // A question that left the ledger and comes back later is open again.
    const { questions, done } = parse(now.text)
    const rows = new Set([...questions, ...done].map(rowOf))
    await update($, sent, all => Object.fromEntries(Object.entries(all).filter(([row]) => rows.has(row))))
  }
  if (now.text !== before.text || now.minutesOld !== before.minutesOld) {
    await update($, snapshot, () => now)
  }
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
    await $.ui.open(PANE)
    return {}
  })

  on('ui.render', { component: 'Pane', requestId: PANE.id }, async ($, e) => {
    const { Box, Button, Text } = $.ui.resolve(e)
    const { path, text, minutesOld } = await read($, snapshot)
    if (text === undefined) {
      return <Text color="error">No ledger found at {path}. Ask the orchestrator to write it again.</Text>
    }
    const openRows = await read($, opened)
    const sentRows = await read($, sent)
    const { questions, running, done, rest } = parse(text)
    const width = e.props.bodyColumns

    const heading = (title: string, count: number, color: string) => (
      <Text bold color={color}>{title} ({count})</Text>
    )

    const question = (one: Question, index: number) => {
      const { number, ask, rec, blocks } = one
      const row = rowOf(one)
      // Yes takes the suggestion, so without one there is nothing to say yes to.
      const yes = /only (?:the user|you) can/i.test(ask) ? 'done' : rec !== undefined ? 'yes' : undefined
      return (
        <Box flexDirection="column">
          <Text wrap="wrap">{number !== undefined && <Text bold>{number}. </Text>}{ask.replace('only the user can', 'only you can')}</Text>
          {rec !== undefined && <Text wrap="wrap"><Text bold>Suggested: </Text>{rec}</Text>}
          {blocks !== undefined && <Text wrap="wrap" dimColor>Blocking: {blocks}</Text>}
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
      const row = kind === 'done' ? rowOf(one) : `running:${name}`
      const isOpen = openRows[row] ?? false
      const find = (label: string) => lines.findLast(line => line.label === label)?.text
      const summary = find('Result') ?? find('Now') ?? lines.at(-1)?.text ?? ''
      const hasNoTab = /^none\b/i.test(find('Tabs') ?? '')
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
            {kind === 'done' && (sentRows[row] !== undefined ? <Text color="success">Sent: {sentRows[row]}</Text> : (
              <Button key={`check:${index}`} onPress={() => void send($, row, `Reviewed: ${name}`)}>Check off</Button>
            ))}
          </Box>
        </Box>
      )
    }

    return (
      <Box flexDirection="column" rowGap={1}>
        <Text wrap="wrap">
          {String(questions.length)} need you · {String(done.length)} to review · {String(running.length)} running{' '}
          <Text dimColor>· updated {ago(minutesOld)}</Text>
        </Text>
        {minutesOld >= OLD_MINUTES && (
          <Text color="warning" wrap="wrap">
            The orchestrator last wrote its ledger {ago(minutesOld)}, so this may be out of date.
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
