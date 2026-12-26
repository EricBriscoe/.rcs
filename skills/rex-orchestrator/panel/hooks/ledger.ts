// Reads the orchestrator's ledger. It is written by hand, so whatever fits no
// pattern is kept as plain text instead of being dropped.

export type Question = { number?: string; ask: string; rec?: string; blocks?: string }
export type Line = { label?: string; text: string }
export type Entry = { name: string; lines: Line[] }
export type Section = { title: string; items: string[] }
export type Ledger = {
  questions: Question[]
  running: Entry[]
  done: Entry[]
  rest: Section[]
}

const STARTS_ITEM = /^(?:[-*+]|#+|[Q#]?\d+[.):])\s/

export const ownerOf = (text: string) => /^Orchestrator:\s*(\S+)/m.exec(text)?.[1]

/** One item per bullet, number, heading or paragraph, its indented lines joined on. */
function itemsOf(lines: string[]): string[] {
  const items: string[] = []
  let isNew = true
  for (const line of lines) {
    const text = line.trim().replaceAll('**', '')
    if (text === '') {
      isNew = true
    } else if (items.length > 0 && (/^\s{2,}/.test(line) || (!isNew && !STARTS_ITEM.test(text)))) {
      items[items.length - 1] += ` ${text.replace(/^[-*+]\s+/, '')}`
      isNew = false
    } else {
      items.push(text.replace(/^(?:[-*+]|#+)\s+/, ''))
      isNew = false
    }
  }
  return items.filter(item => !/^\(?(?:none|nothing)\)?\.?$/i.test(item))
}

function questionOf(item: string): Question {
  const [, number, body = item] = /^(?:\[.?\]\s*)?[Q#]?(\d+)[.):]\s*(.*)$/s.exec(item) ?? []
  const [ask = '', ...labelled] = body.split(/\s*\b(Rec(?:ommend(?:ed|ation))?|Blocks):\s*/)
  const question: Question = { number, ask }
  for (let i = 0; i < labelled.length; i += 2) {
    const key = labelled[i] === 'Blocks' ? 'blocks' : 'rec'
    question[key] = [question[key], labelled[i + 1]].filter(Boolean).join(' ')
  }
  return question
}

function lineOf(item: string): Line {
  const [, label, text] = /^([A-Z][A-Za-z ]{1,20}):\s+(.+)$/s.exec(item) ?? []
  return label !== undefined && text !== undefined ? { label, text } : { text: item }
}

function entriesOf(lines: string[]): Entry[] {
  const firstName = lines.findIndex(line => /^###/.test(line))
  const loose = firstName < 0 ? lines : lines.slice(0, firstName)
  const entries = itemsOf(loose).map((item): Entry => {
    const [, name, text] = /^(.{1,60}?):\s+(.+)$/s.exec(item) ?? []
    return name !== undefined && text !== undefined
      ? { name, lines: [{ text }] }
      : { name: item, lines: [] }
  })
  let own: string[] = []
  const close = (entry: Entry | undefined) => entry?.lines.push(...itemsOf(own).map(lineOf))
  let entry: Entry | undefined
  for (const line of firstName < 0 ? [] : lines.slice(firstName)) {
    if (/^###/.test(line)) {
      close(entry)
      own = []
      entry = { name: line.replace(/^#+\s*/, '').trim() || 'No name', lines: [] }
      entries.push(entry)
    } else {
      own.push(line)
    }
  }
  close(entry)
  return entries
}

export type Kind = 'question' | 'done' | 'running'

/** Names a row, to remember what was sent from it and when it changed. */
export const rowOf = (kind: Kind, one: Question | Entry) =>
  `${kind} ${'ask' in one ? one.number ?? one.ask : one.name}`

/** What each row says, by its name. Moving a task to another tab is no news. */
export function textsOf({ questions, done, running }: Ledger): Record<string, string> {
  const entries = (kind: Kind, all: Entry[]) => all.map(one =>
    [rowOf(kind, one), JSON.stringify(one.lines.filter(line => line.label !== 'Tabs'))])
  return Object.fromEntries([
    ...questions.map(one => [rowOf('question', one), JSON.stringify([one.ask, one.rec, one.blocks])]),
    ...entries('done', done),
    ...entries('running', running),
  ])
}

export function parse(text: string): Ledger {
  const ledger: Ledger = { questions: [], running: [], done: [], rest: [] }
  const sections: { title: string; lines: string[] }[] = [{ title: 'Notes', lines: [] }]
  for (const line of text.split(/\r?\n/)) {
    if (/^##?\s/.test(line)) sections.push({ title: line.replace(/^#+\s*/, '').trim(), lines: [] })
    else if (!/^Orchestrator:/.test(line)) sections.at(-1)?.lines.push(line)
  }
  for (const { title, lines } of sections) {
    if (/^needs you/i.test(title)) ledger.questions.push(...itemsOf(lines).map(questionOf))
    else if (/^(?:outcomes|running)/i.test(title)) ledger.running.push(...entriesOf(lines))
    else if (/^done/i.test(title)) ledger.done.push(...entriesOf(lines))
    else {
      const items = itemsOf(lines)
      if (items.length > 0) ledger.rest.push({ title, items })
    }
  }
  return ledger
}
