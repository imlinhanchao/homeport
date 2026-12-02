<template>
  <div class="space-y-2.5 text-sm leading-relaxed" style="color: var(--text-primary)">
    <template v-for="(block, idx) in blocks" :key="idx">
      <!-- Fenced Code Block -->
      <div
        v-if="block.kind === 'code'"
        class="rounded-xl overflow-hidden border"
        style="background: var(--bg-terminal); border-color: var(--border-subtle)"
      >
        <div
          class="px-3 py-1.5 flex items-center justify-between gap-2 text-xs"
          style="background: rgba(255,255,255,0.04); color: var(--text-muted)"
        >
          <span class="mono">{{ block.meta || 'code' }}</span>
          <div class="flex items-center gap-2">
            <button
              type="button"
              @click="copyCode(block.text, idx)"
              class="inline-flex items-center gap-1 px-2 py-0.5 rounded hover:opacity-100 opacity-80 cursor-pointer text-xs"
              :style="{ color: copiedIdx === idx ? 'var(--ok)' : '#cbd5e1' }"
            >
              <Check v-if="copiedIdx === idx" class="w-3.5 h-3.5" />
              <Copy v-else class="w-3.5 h-3.5" />
              <span>{{ copiedIdx === idx ? '已复制' : '复制' }}</span>
            </button>
            <button
              v-if="showInsert && isShellLang(block.meta)"
              type="button"
              @click="emit('insert-code', block.text)"
              class="inline-flex items-center gap-1 px-2 py-0.5 rounded text-xs font-semibold cursor-pointer"
              style="background: var(--brand-soft); color: var(--brand)"
            >
              <Terminal class="w-3.5 h-3.5" />
              <span>{{ insertLabel }}</span>
            </button>
          </div>
        </div>
        <pre class="p-3 overflow-x-auto mono text-xs leading-relaxed m-0" style="color: var(--text-terminal)"><code>{{ block.text }}</code></pre>
      </div>

      <!-- Horizontal Rule -->
      <hr
        v-else-if="block.kind === 'hr'"
        class="my-2 border-0 border-t"
        style="border-color: var(--border-subtle)"
      />

      <!-- GFM Table -->
      <div
        v-else-if="block.kind === 'table'"
        class="rounded-xl overflow-hidden border"
        style="border-color: var(--border-subtle); background: var(--bg-surface)"
      >
        <div class="overflow-x-auto">
          <table class="w-full border-collapse text-xs sm:text-[13px]">
            <thead>
              <tr style="background: var(--bg-elevated)">
                <th
                  v-for="(hdr, hIdx) in block.headers"
                  :key="hIdx"
                  class="px-3 py-2 font-bold border-b"
                  :style="{
                    textAlign: block.alignments[hIdx] || 'left',
                    borderColor: 'var(--border-subtle)',
                    borderRight: hIdx < block.headers.length - 1 ? '1px solid var(--border-subtle)' : 'none',
                  }"
                >
                  <InlineText :text="hdr" code-bg="var(--bg-surface)" />
                </th>
              </tr>
            </thead>
            <tbody>
              <tr
                v-for="(row, rIdx) in block.rows"
                :key="rIdx"
                :style="{ background: rIdx % 2 === 1 ? 'rgba(255,255,255,0.02)' : 'transparent' }"
              >
                <td
                  v-for="(cell, cIdx) in row"
                  :key="cIdx"
                  class="px-3 py-1.5 align-top border-t"
                  :style="{
                    textAlign: block.alignments[cIdx] || 'left',
                    borderColor: 'var(--border-subtle)',
                    borderRight: cIdx < row.length - 1 ? '1px solid var(--border-subtle)' : 'none',
                  }"
                >
                  <InlineText :text="cell" />
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>

      <!-- Heading -->
      <div
        v-else-if="block.kind === 'heading'"
        class="font-bold pt-1"
        :class="headingClass(block.level)"
        :style="block.level >= 6 ? { color: 'var(--text-secondary)' } : undefined"
      >
        <InlineText :text="block.text" />
      </div>

      <!-- Blockquote -->
      <div
        v-else-if="block.kind === 'quote'"
        class="pl-3 py-1.5 pr-2 rounded-r-lg border-l-3 text-xs sm:text-sm whitespace-pre-wrap"
        style="border-color: var(--brand); background: var(--bg-elevated); color: var(--text-secondary)"
      >
        <InlineText :text="block.text" code-bg="var(--bg-surface)" />
      </div>

      <!-- List Item -->
      <div
        v-else-if="block.kind === 'list'"
        class="flex items-start gap-2"
        :style="{ paddingLeft: `${4 + block.indent * 14}px` }"
      >
        <span
          v-if="block.checked !== null"
          class="shrink-0 mt-0.5 text-xs font-bold leading-none select-none"
          :style="{ color: block.checked ? 'var(--ok)' : 'var(--text-muted)' }"
        >
          {{ block.checked ? '☑' : '☐' }}
        </span>
        <span v-else class="font-bold shrink-0" style="color: var(--brand)">{{ block.meta || '•' }}</span>
        <div class="min-w-0 flex-1">
          <InlineText :text="block.text" />
        </div>
      </div>

      <!-- Paragraph -->
      <p v-else class="m-0 whitespace-pre-wrap">
        <InlineText :text="block.text" />
      </p>
    </template>
  </div>
</template>

<script setup lang="ts">
import { computed, defineComponent, h, ref, type VNodeChild } from 'vue'
import { Check, Copy, Terminal } from 'lucide-vue-next'

const props = withDefaults(
  defineProps<{
    content: string
    showInsert?: boolean
    insertLabel?: string
  }>(),
  {
    showInsert: false,
    insertLabel: '填入终端'
  }
)

const emit = defineEmits<{
  (e: 'insert-code', code: string): void
}>()

const copiedIdx = ref<number | null>(null)

function copyCode(text: string, idx: number) {
  navigator.clipboard?.writeText(text).catch(() => {})
  copiedIdx.value = idx
  window.setTimeout(() => {
    if (copiedIdx.value === idx) copiedIdx.value = null
  }, 1800)
}

function isShellLang(lang: string) {
  if (!lang) return true
  return ['bash', 'sh', 'shell', 'zsh', 'powershell', 'pwsh', 'ps1', 'cmd', 'bat'].includes(lang.toLowerCase())
}

function headingClass(level: number) {
  switch (level) {
    case 1:
      return 'text-base'
    case 2:
      return 'text-[15px]'
    case 3:
      return 'text-sm'
    default:
      return 'text-[13.5px]'
  }
}

type CellAlign = 'left' | 'center' | 'right'

interface MdBlock {
  kind: 'paragraph' | 'heading' | 'code' | 'list' | 'quote' | 'table' | 'hr'
  text: string
  meta: string
  level: number
  headers: string[]
  rows: string[][]
  alignments: CellAlign[]
  indent: number
  checked: boolean | null
}

const hrRe = /^\s*([-*_])(\s*\1){2,}\s*$/
const headingRe = /^(#{1,6})\s+(.+?)(?:\s+#+)?$/
const tableSepMultiRe = /^\s*\|?\s*:?-{1,}:?\s*(\|\s*:?-{1,}:?\s*)+\|?\s*$/
const tableSepSingleRe = /^\s*\|\s*:?-{1,}:?\s*\|?\s*$/
const bulletRe = /^(\s*)([-*+])\s+(.+)$/
const orderedRe = /^(\s*)(\d+[.)])\s+(.+)$/
const taskRe = /^\[([ xX])\]\s+(.*)$/

function isTableSeparator(line: string): boolean {
  const t = line.trim()
  return tableSepMultiRe.test(t) || tableSepSingleRe.test(t)
}

function splitTableRow(line: string): string[] {
  let raw = line.trim()
  if (raw.startsWith('|')) raw = raw.slice(1)
  if (raw.endsWith('|') && !(raw.length >= 2 && raw[raw.length - 2] === '\\')) {
    raw = raw.slice(0, -1)
  }
  const cells: string[] = []
  let cur = ''
  for (let i = 0; i < raw.length; i++) {
    const ch = raw[i]
    if (ch === '\\' && i + 1 < raw.length && raw[i + 1] === '|') {
      cur += '|'
      i++
    } else if (ch === '|') {
      cells.push(cur.trim())
      cur = ''
    } else {
      cur += ch
    }
  }
  cells.push(cur.trim())
  return cells
}

function computeIndent(leading: string): number {
  const spaces = leading.replace(/\t/g, '  ').length
  return Math.min(4, Math.floor(spaces / 2))
}

const blocks = computed<MdBlock[]>(() => {
  const lines = (props.content || '').replace(/\r\n/g, '\n').split('\n')
  const out: MdBlock[] = []
  let paraBuf: string[] = []

  const flushPara = () => {
    if (paraBuf.length > 0) {
      out.push({
        kind: 'paragraph',
        text: paraBuf.join('\n').trim(),
        meta: '',
        level: 1,
        headers: [],
        rows: [],
        alignments: [],
        indent: 0,
        checked: null,
      })
      paraBuf = []
    }
  }

  let i = 0
  while (i < lines.length) {
    const line = lines[i]
    const trimmed = line.trim()

    if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
      flushPara()
      const fence = trimmed.startsWith('~~~') ? '~~~' : '```'
      const lang = trimmed.slice(3).trim()
      const codeLines: string[] = []
      i++
      while (i < lines.length && !lines[i].trim().startsWith(fence)) {
        codeLines.push(lines[i])
        i++
      }
      if (i < lines.length && lines[i].trim().startsWith(fence)) i++
      out.push({
        kind: 'code',
        text: codeLines.join('\n').replace(/\s+$/, ''),
        meta: lang,
        level: 1,
        headers: [],
        rows: [],
        alignments: [],
        indent: 0,
        checked: null,
      })
      continue
    }

    if (!trimmed) {
      flushPara()
      i++
      continue
    }

    if (hrRe.test(trimmed)) {
      flushPara()
      out.push({
        kind: 'hr',
        text: '',
        meta: '',
        level: 1,
        headers: [],
        rows: [],
        alignments: [],
        indent: 0,
        checked: null,
      })
      i++
      continue
    }

    const hMatch = trimmed.match(headingRe)
    if (hMatch) {
      flushPara()
      out.push({
        kind: 'heading',
        text: hMatch[2].trim(),
        meta: '',
        level: hMatch[1].length,
        headers: [],
        rows: [],
        alignments: [],
        indent: 0,
        checked: null,
      })
      i++
      continue
    }

    if (line.includes('|') && i + 1 < lines.length && isTableSeparator(lines[i + 1])) {
      flushPara()
      const headers = splitTableRow(line)
      const sepCells = splitTableRow(lines[i + 1])
      const colCount = headers.length > 0 ? headers.length : sepCells.length
      const alignments: CellAlign[] = Array.from({ length: colCount }, (_, idx) => {
        const cell = (sepCells[idx] || '').trim()
        const left = cell.startsWith(':')
        const right = cell.endsWith(':')
        if (left && right) return 'center'
        if (right) return 'right'
        return 'left'
      })
      const rows: string[][] = []
      i += 2
      while (i < lines.length) {
        const rowTrimmed = lines[i].trim()
        if (
          !rowTrimmed ||
          !lines[i].includes('|') ||
          rowTrimmed.startsWith('```') ||
          rowTrimmed.startsWith('~~~') ||
          hrRe.test(rowTrimmed) ||
          headingRe.test(rowTrimmed)
        ) {
          break
        }
        const cells = splitTableRow(lines[i])
        rows.push(Array.from({ length: colCount }, (_, idx) => cells[idx] ?? ''))
        i++
      }
      out.push({
        kind: 'table',
        text: '',
        meta: '',
        level: 1,
        headers: Array.from({ length: colCount }, (_, idx) => headers[idx] ?? ''),
        rows,
        alignments,
        indent: 0,
        checked: null,
      })
      continue
    }

    if (trimmed.startsWith('>')) {
      flushPara()
      const qLines: string[] = []
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        let q = lines[i].trim().slice(1)
        if (q.startsWith(' ')) q = q.slice(1)
        qLines.push(q)
        i++
      }
      out.push({
        kind: 'quote',
        text: qLines.join('\n'),
        meta: '',
        level: 1,
        headers: [],
        rows: [],
        alignments: [],
        indent: 0,
        checked: null,
      })
      continue
    }

    const bMatch = line.match(bulletRe)
    if (bMatch) {
      flushPara()
      const indent = computeIndent(bMatch[1])
      let body = bMatch[3]
      let checked: boolean | null = null
      const tMatch = body.match(taskRe)
      if (tMatch) {
        checked = tMatch[1].toLowerCase() === 'x'
        body = tMatch[2]
      }
      out.push({
        kind: 'list',
        text: body,
        meta: '•',
        level: 1,
        headers: [],
        rows: [],
        alignments: [],
        indent,
        checked,
      })
      i++
      continue
    }

    const nMatch = line.match(orderedRe)
    if (nMatch) {
      flushPara()
      const indent = computeIndent(nMatch[1])
      let body = nMatch[3]
      let checked: boolean | null = null
      const tMatch = body.match(taskRe)
      if (tMatch) {
        checked = tMatch[1].toLowerCase() === 'x'
        body = tMatch[2]
      }
      out.push({
        kind: 'list',
        text: body,
        meta: nMatch[2],
        level: 1,
        headers: [],
        rows: [],
        alignments: [],
        indent,
        checked,
      })
      i++
      continue
    }

    paraBuf.push(line)
    i++
  }
  flushPara()
  return out
})

const inlineTokenSource =
  '`([^`]+)`' +
  '|\\[([^\\]]+)\\]\\(([^)\\s]+)\\)' +
  '|\\*\\*\\*(.+?)\\*\\*\\*' +
  '|(?<![A-Za-z0-9_])___(.+?)___(?![A-Za-z0-9_])' +
  '|\\*\\*(.+?)\\*\\*' +
  '|(?<![A-Za-z0-9_])__(.+?)__(?![A-Za-z0-9_])' +
  '|~~(.+?)~~' +
  '|\\*([^\\s*](?:[^*]*?[^\\s*])?)\\*' +
  '|(?<![A-Za-z0-9_])_([^\\s_](?:[^_]*?[^\\s_])?)_(?![A-Za-z0-9_])'

function isSafeLinkUrl(url: string): boolean {
  return /^(https?:\/\/|mailto:)/i.test(url.trim())
}

function renderInlineNodes(text: string, codeBg: string): VNodeChild[] {
  if (!text) return []
  const reg = new RegExp(inlineTokenSource, 'g')
  const nodes: VNodeChild[] = []
  let last = 0
  let m: RegExpExecArray | null
  while ((m = reg.exec(text)) !== null) {
    if (m.index > last) {
      nodes.push(text.slice(last, m.index))
    }
    if (m[1] !== undefined) {
      nodes.push(
        h(
          'code',
          {
            class: 'px-1.5 py-0.5 rounded mono text-xs',
            style: { background: codeBg, color: 'var(--brand)' }
          },
          m[1]
        )
      )
    } else if (m[2] !== undefined && m[3] !== undefined) {
      const inner = renderInlineNodes(m[2], codeBg)
      if (isSafeLinkUrl(m[3])) {
        nodes.push(
          h(
            'a',
            {
              href: m[3],
              target: '_blank',
              rel: 'noopener noreferrer',
              class: 'underline',
              style: { color: 'var(--brand)' }
            },
            inner
          )
        )
      } else {
        nodes.push(h('span', { class: 'underline', style: { color: 'var(--brand)' } }, inner))
      }
    } else if (m[4] !== undefined || m[5] !== undefined) {
      const inner = renderInlineNodes(m[4] ?? m[5], codeBg)
      nodes.push(h('strong', null, [h('em', null, inner)]))
    } else if (m[6] !== undefined || m[7] !== undefined) {
      nodes.push(h('strong', null, renderInlineNodes(m[6] ?? m[7], codeBg)))
    } else if (m[8] !== undefined) {
      nodes.push(h('del', { class: 'line-through opacity-80' }, renderInlineNodes(m[8], codeBg)))
    } else if (m[9] !== undefined || m[10] !== undefined) {
      nodes.push(h('em', null, renderInlineNodes(m[9] ?? m[10], codeBg)))
    } else {
      nodes.push(m[0])
    }
    last = reg.lastIndex
  }
  if (last < text.length) {
    nodes.push(text.slice(last))
  }
  return nodes
}

const InlineText = defineComponent({
  name: 'InlineText',
  props: {
    text: { type: String, required: true },
    codeBg: { type: String, default: 'var(--bg-elevated)' }
  },
  setup(p) {
    return () => renderInlineNodes(p.text, p.codeBg)
  }
})
</script>
