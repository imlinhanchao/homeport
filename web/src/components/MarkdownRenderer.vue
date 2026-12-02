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

      <!-- Heading -->
      <div
        v-else-if="block.kind === 'heading'"
        class="font-bold pt-1"
        :class="block.level === 1 ? 'text-base' : 'text-[15px]'"
      >
        <template v-for="(seg, sidx) in parseInline(block.text)" :key="sidx">
          <code v-if="seg.kind === 'code'" class="px-1.5 py-0.5 rounded mono text-xs" style="background: var(--bg-elevated); color: var(--brand)">{{ seg.text }}</code>
          <strong v-else-if="seg.kind === 'bold'">{{ seg.text }}</strong>
          <em v-else-if="seg.kind === 'italic'">{{ seg.text }}</em>
          <span v-else>{{ seg.text }}</span>
        </template>
      </div>

      <!-- Blockquote -->
      <div
        v-else-if="block.kind === 'quote'"
        class="pl-3 py-1.5 pr-2 rounded-r-lg border-l-3 text-xs sm:text-sm whitespace-pre-wrap"
        style="border-color: var(--brand); background: var(--bg-elevated); color: var(--text-secondary)"
      >
        <template v-for="(seg, sidx) in parseInline(block.text)" :key="sidx">
          <code v-if="seg.kind === 'code'" class="px-1.5 py-0.5 rounded mono text-xs" style="background: var(--bg-surface); color: var(--brand)">{{ seg.text }}</code>
          <strong v-else-if="seg.kind === 'bold'">{{ seg.text }}</strong>
          <em v-else-if="seg.kind === 'italic'">{{ seg.text }}</em>
          <span v-else>{{ seg.text }}</span>
        </template>
      </div>

      <!-- List Item -->
      <div v-else-if="block.kind === 'list'" class="flex items-start gap-2 pl-1">
        <span class="font-bold shrink-0" style="color: var(--brand)">{{ block.meta || '•' }}</span>
        <div class="min-w-0 flex-1">
          <template v-for="(seg, sidx) in parseInline(block.text)" :key="sidx">
            <code v-if="seg.kind === 'code'" class="px-1.5 py-0.5 rounded mono text-xs" style="background: var(--bg-elevated); color: var(--brand)">{{ seg.text }}</code>
            <strong v-else-if="seg.kind === 'bold'">{{ seg.text }}</strong>
            <em v-else-if="seg.kind === 'italic'">{{ seg.text }}</em>
            <span v-else>{{ seg.text }}</span>
          </template>
        </div>
      </div>

      <!-- Paragraph -->
      <p v-else class="m-0 whitespace-pre-wrap">
        <template v-for="(seg, sidx) in parseInline(block.text)" :key="sidx">
          <code v-if="seg.kind === 'code'" class="px-1.5 py-0.5 rounded mono text-xs" style="background: var(--bg-elevated); color: var(--brand)">{{ seg.text }}</code>
          <strong v-else-if="seg.kind === 'bold'">{{ seg.text }}</strong>
          <em v-else-if="seg.kind === 'italic'">{{ seg.text }}</em>
          <span v-else>{{ seg.text }}</span>
        </template>
      </p>
    </template>
  </div>
</template>

<script setup lang="ts">
import { computed, ref } from 'vue'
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

interface MdBlock {
  kind: 'paragraph' | 'heading' | 'code' | 'list' | 'quote'
  text: string
  meta: string
  level: number
}

const blocks = computed<MdBlock[]>(() => {
  const lines = (props.content || '').replace(/\r\n/g, '\n').split('\n')
  const out: MdBlock[] = []
  let paraBuf: string[] = []

  const flushPara = () => {
    if (paraBuf.length > 0) {
      out.push({ kind: 'paragraph', text: paraBuf.join('\n').trim(), meta: '', level: 1 })
      paraBuf = []
    }
  }

  let i = 0
  while (i < lines.length) {
    const line = lines[i]
    const trimmed = line.trim()

    if (trimmed.startsWith('```')) {
      flushPara()
      const lang = trimmed.slice(3).trim()
      const codeLines: string[] = []
      i++
      while (i < lines.length && !lines[i].trim().startsWith('```')) {
        codeLines.push(lines[i])
        i++
      }
      if (i < lines.length && lines[i].trim().startsWith('```')) i++
      out.push({ kind: 'code', text: codeLines.join('\n').replace(/\s+$/, ''), meta: lang, level: 1 })
      continue
    }

    if (!trimmed) {
      flushPara()
      i++
      continue
    }

    const hMatch = trimmed.match(/^(#{1,3})\s+(.+)$/)
    if (hMatch) {
      flushPara()
      out.push({ kind: 'heading', text: hMatch[2].trim(), meta: '', level: hMatch[1].length })
      i++
      continue
    }

    if (trimmed.startsWith('> ')) {
      flushPara()
      const qLines: string[] = []
      while (i < lines.length && lines[i].trim().startsWith('> ')) {
        qLines.push(lines[i].trim().slice(2))
        i++
      }
      out.push({ kind: 'quote', text: qLines.join('\n'), meta: '', level: 1 })
      continue
    }

    const bMatch = trimmed.match(/^[-*+]\s+(.+)$/)
    if (bMatch) {
      flushPara()
      out.push({ kind: 'list', text: bMatch[1], meta: '•', level: 1 })
      i++
      continue
    }

    const nMatch = trimmed.match(/^(\d+\.)\s+(.+)$/)
    if (nMatch) {
      flushPara()
      out.push({ kind: 'list', text: nMatch[2], meta: nMatch[1], level: 1 })
      i++
      continue
    }

    paraBuf.push(line)
    i++
  }
  flushPara()
  return out
})

interface InlineSeg {
  kind: 'text' | 'code' | 'bold' | 'italic'
  text: string
}

function parseInline(text: string): InlineSeg[] {
  const segs: InlineSeg[] = []
  const reg = /(`[^`]+`|\*\*[^*]+\*\*|\*[^*]+\*)/g
  let last = 0
  let m: RegExpExecArray | null
  while ((m = reg.exec(text)) !== null) {
    if (m.index > last) {
      segs.push({ kind: 'text', text: text.slice(last, m.index) })
    }
    const tok = m[0]
    if (tok.startsWith('`') && tok.endsWith('`') && tok.length >= 2) {
      segs.push({ kind: 'code', text: tok.slice(1, -1) })
    } else if (tok.startsWith('**') && tok.endsWith('**') && tok.length >= 4) {
      segs.push({ kind: 'bold', text: tok.slice(2, -2) })
    } else if (tok.startsWith('*') && tok.endsWith('*') && tok.length >= 2) {
      segs.push({ kind: 'italic', text: tok.slice(1, -1) })
    } else {
      segs.push({ kind: 'text', text: tok })
    }
    last = reg.lastIndex
  }
  if (last < text.length) {
    segs.push({ kind: 'text', text: text.slice(last) })
  }
  return segs
}
</script>
