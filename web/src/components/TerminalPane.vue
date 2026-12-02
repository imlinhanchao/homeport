<template>
  <div class="flex flex-col h-full min-h-0">
    <!-- Snippets & Session Controls -->
    <div
      class="px-2.5 sm:px-3.5 py-1.5 border-b flex items-center justify-between gap-2 text-xs"
      style="background: var(--bg-surface); border-color: var(--border-subtle)"
    >
      <div class="flex items-center gap-1.5 sm:gap-2 min-w-0 flex-1">
        <span class="ops-badge mono shrink-0" :class="connected ? 'ops-badge-ok' : 'ops-badge-warn'">
          <span class="w-1.5 h-1.5 rounded-full" :style="{ background: connected ? 'var(--ok)' : 'var(--warn)' }" />
          {{ connected ? '已连接' : '已断开' }}
        </span>
        <span v-if="sessionId" class="mono text-xs shrink-0 hidden xl:inline" style="color: var(--text-muted)">
          SID: {{ sessionId.slice(0, 8) }}
        </span>
        <div class="h-3.5 w-px shrink-0 hidden sm:block" style="background: var(--border-subtle)"></div>
        <span style="color: var(--text-muted)" class="shrink-0 hidden md:inline">快捷命令:</span>
        <div class="hidden sm:flex items-center gap-1.5 min-w-0 flex-1 overflow-x-auto no-scrollbar py-0.5">
          <n-button
            v-for="sn in filteredSnippets"
            :key="sn.id"
            size="tiny"
            secondary
            class="shrink-0"
            @click="sendCommand(sn.content + '\n')"
            :title="sn.content"
          >
            {{ sn.name }}
          </n-button>
        </div>
      </div>
      <div class="flex items-center gap-1.5 shrink-0">
        <slot name="mobile-actions" />
        <n-dropdown v-if="snippetMenuOptions.length > 0" :options="snippetMenuOptions" @select="onSelectSnippet">
          <n-button size="tiny" secondary>快捷指令</n-button>
        </n-dropdown>
        <n-button size="tiny" secondary @click="reconnect">
          <template #icon><RefreshCw class="w-3 h-3" /></template>
          重连
        </n-button>
      </div>
    </div>

    <!-- XTerm Mount (zero padding on mount container so FitAddon computes exact row height without clipping bottom row) -->
    <div class="flex-1 min-h-0 px-2 sm:px-2.5 py-1.5 flex flex-col overflow-hidden" style="background: var(--bg-terminal)">
      <div ref="termContainer" class="flex-1 min-h-0 w-full h-full overflow-hidden"></div>
    </div>

    <!-- Prominent Disconnected Reconnect Banner -->
    <div
      v-if="!connected"
      class="mx-2.5 my-2 px-3.5 py-2.5 rounded-xl border flex items-center justify-between gap-3 shrink-0"
      style="background: var(--crit-soft); border-color: rgba(239, 68, 68, 0.45)"
    >
      <div class="flex items-center gap-2.5 min-w-0">
        <Unplug class="w-4 h-4 shrink-0" style="color: var(--crit)" />
        <div class="min-w-0">
          <div class="text-xs sm:text-sm font-semibold text-white">连接已断开</div>
          <div class="text-[11px] truncate" style="color: rgba(255,255,255,0.72)">点击右侧按钮立即重新建立 SSH 会话</div>
        </div>
      </div>
      <n-button size="small" type="primary" @click="reconnect" class="shrink-0">
        <template #icon><RefreshCw class="w-3.5 h-3.5" /></template>
        重新连接
      </n-button>
    </div>

    <!-- Mobile / Tablet Virtual Key Bar (bottom thumb zone) -->
    <div
      class="lg:hidden px-2 py-1.5 border-t flex items-center gap-1.5 overflow-x-auto no-scrollbar shrink-0"
      style="background: var(--bg-terminal); border-color: rgba(255, 255, 255, 0.08)"
    >
      <n-button
        v-for="vk in virtualKeys"
        :key="vk.label"
        size="tiny"
        secondary
        class="shrink-0 mono"
        @click="sendCommand(vk.seq)"
      >
        {{ vk.label }}
      </n-button>
    </div>
  </div>
</template>

<script setup lang="ts">
import { computed, nextTick, onActivated, onBeforeUnmount, onMounted, ref } from 'vue'
import { NButton, NDropdown } from 'naive-ui'
import { RefreshCw, Unplug } from 'lucide-vue-next'
import { Terminal } from '@xterm/xterm'
import { FitAddon } from '@xterm/addon-fit'
import { apiFetch, getAccessToken } from '@/api/client'
import { detectServerOS, useAppStore } from '@/stores/app'

const props = defineProps<{
  serverId: string
  initialSessionId?: string
}>()

const emit = defineEmits<{
  (e: 'session-ready', sessionId: string): void
}>()

const store = useAppStore()
const termContainer = ref<HTMLElement>()
const connected = ref(false)
const sessionId = ref(props.initialSessionId || '')
const snippets = ref<Array<{ id: string; name: string; category: string; content: string }>>([])

const filteredSnippets = computed(() => {
  const srv = store.servers.find((s) => s.id === props.serverId)
  const os = detectServerOS(srv)
  if (os === 'windows') {
    const win = snippets.value.filter((sn) => sn.category === 'windows')
    return win.length ? win : snippets.value
  }
  if (os === 'darwin') {
    const mac = snippets.value.filter((sn) => sn.category === 'macos')
    return mac.length ? mac : snippets.value.filter((sn) => sn.category !== 'windows')
  }
  return snippets.value.filter((sn) => sn.category !== 'windows' && sn.category !== 'macos')
})

const snippetMenuOptions = computed(() =>
  filteredSnippets.value.map((sn) => ({
    label: sn.name,
    key: sn.content
  }))
)

const virtualKeys = [
  { label: 'Esc', seq: '\x1b' },
  { label: 'Tab', seq: '\t' },
  { label: 'Ctrl+C', seq: '\x03' },
  { label: 'Ctrl+D', seq: '\x04' },
  { label: 'Ctrl+L', seq: '\x0c' },
  { label: '↑', seq: '\x1b[A' },
  { label: '↓', seq: '\x1b[B' },
  { label: '←', seq: '\x1b[D' },
  { label: '→', seq: '\x1b[C' },
  { label: '/', seq: '/' },
  { label: '-', seq: '-' },
  { label: '|', seq: '|' }
]

function onSelectSnippet(cmd: string | number) {
  sendCommand(String(cmd) + '\n')
}

let term: Terminal | null = null
let fitAddon: FitAddon | null = null
let ws: WebSocket | null = null
let resizeObs: ResizeObserver | null = null
let fitRaf = 0

function safeFit(focus = false) {
  if (fitRaf) cancelAnimationFrame(fitRaf)
  fitRaf = requestAnimationFrame(() => {
    fitRaf = 0
    if (!fitAddon || !term || !termContainer.value) return
    if (termContainer.value.clientWidth === 0 || termContainer.value.clientHeight === 0) return
    fitAddon.fit()
    if (ws && ws.readyState === WebSocket.OPEN) {
      ws.send(JSON.stringify({ type: 'resize', cols: term.cols, rows: term.rows }))
    }
    if (focus) term.focus()
  })
}

function sendCommand(text: string) {
  if (ws && ws.readyState === WebSocket.OPEN) {
    const encoder = new TextEncoder()
    ws.send(encoder.encode(text))
    term?.focus()
  }
}

defineExpose({
  sendCommand,
  getSessionId: () => sessionId.value
})

function connectWS() {
  if (!term) return
  if (ws) {
    ws.close()
    ws = null
  }
  const token = getAccessToken()
  const proto = location.protocol === 'https:' ? 'wss:' : 'ws:'
  const cols = term.cols || 120
  const rows = term.rows || 36
  const sidParam = sessionId.value ? `&session_id=${encodeURIComponent(sessionId.value)}` : ''
  const url = `${proto}//${location.host}/api/v1/ws/terminal/${props.serverId}?token=${encodeURIComponent(token)}&cols=${cols}&rows=${rows}${sidParam}`

  const socket = new WebSocket(url)
  socket.binaryType = 'arraybuffer'
  ws = socket

  const decoder = new TextDecoder('utf-8')

  socket.onopen = () => {
    connected.value = true
  }

  socket.onmessage = (ev) => {
    if (ev.data instanceof ArrayBuffer) {
      const text = decoder.decode(new Uint8Array(ev.data), { stream: true })
      if (text) term?.write(text)
      return
    }
    try {
      const msg = JSON.parse(String(ev.data))
      if (msg.type === 'session') {
        sessionId.value = msg.session_id
        emit('session-ready', msg.session_id)
        if (msg.resumed) {
          term?.write('\r\n\x1b[36m[Homeport] 已恢复断线驻留会话\x1b[0m\r\n')
        }
      } else if (msg.type === 'error') {
        term?.write(`\r\n\x1b[31m[SSH Error] ${msg.message}\x1b[0m\r\n`)
      } else if (msg.type === 'exit') {
        term?.write(`\r\n\x1b[33m[Process exited with code ${msg.code}]\x1b[0m\r\n`)
        connected.value = false
      }
    } catch {
      term?.write(String(ev.data))
    }
  }

  socket.onclose = () => {
    connected.value = false
  }
}

function reconnect() {
  connectWS()
}

onMounted(async () => {
  snippets.value = await apiFetch('/api/v1/snippets').catch(() => [])

  term = new Terminal({
    cursorBlink: true,
    fontSize: 13,
    lineHeight: 1.25,
    fontWeight: '400',
    fontWeightBold: '600',
    customGlyphs: true,
    rescaleOverlappingGlyphs: true,
    fontFamily: "ui-monospace, SFMono-Regular, 'SF Mono', Menlo, Consolas, 'Liberation Mono', 'Noto Sans Mono CJK SC', monospace",
    theme: {
      background: '#07090d',
      foreground: '#e6edf3',
      cursor: '#f2a33c',
      selectionBackground: 'rgba(242,163,60,0.22)'
    }
  })
  fitAddon = new FitAddon()
  term.loadAddon(fitAddon)
  if (termContainer.value) {
    term.open(termContainer.value)
    safeFit()
  }
  if (typeof document !== 'undefined' && 'fonts' in document) {
    document.fonts.ready.then(() => safeFit()).catch(() => {})
  }

  const encoder = new TextEncoder()
  term.onData((data) => {
    if (ws && ws.readyState === WebSocket.OPEN) {
      ws.send(encoder.encode(data))
    }
  })

  resizeObs = new ResizeObserver(() => {
    safeFit()
  })
  if (termContainer.value) {
    resizeObs.observe(termContainer.value)
  }

  connectWS()
})

onActivated(() => {
  nextTick(() => safeFit(true))
})

onBeforeUnmount(() => {
  if (fitRaf) cancelAnimationFrame(fitRaf)
  resizeObs?.disconnect()
  if (ws) ws.close()
  term?.dispose()
})
</script>
