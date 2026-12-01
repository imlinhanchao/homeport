<template>
  <div class="flex flex-col h-full min-h-0">
    <!-- Snippets & Session Controls -->
    <div
      class="px-3.5 py-2 border-b flex items-center justify-between gap-2 text-xs"
      style="background: var(--bg-surface); border-color: var(--border-subtle)"
    >
      <div class="flex items-center gap-2 overflow-x-auto">
        <span class="ops-badge mono" :class="connected ? 'ops-badge-ok' : 'ops-badge-warn'">
          <span class="w-1.5 h-1.5 rounded-full" :style="{ background: connected ? 'var(--ok)' : 'var(--warn)' }" />
          {{ connected ? 'PTY 已连接' : '已断开' }}
        </span>
        <span v-if="sessionId" class="mono text-xs" style="color: var(--text-muted)">SID: {{ sessionId.slice(0, 8) }}</span>
        <div class="h-3.5 w-px" style="background: var(--border-subtle)"></div>
        <span style="color: var(--text-muted)" class="shrink-0">快捷命令:</span>
        <n-button
          v-for="sn in filteredSnippets"
          :key="sn.id"
          size="tiny"
          secondary
          @click="sendCommand(sn.content + '\n')"
          :title="sn.content"
        >
          {{ sn.name }}
        </n-button>
      </div>
      <div class="flex items-center gap-1.5 shrink-0">
        <n-button size="tiny" secondary @click="reconnect">
          <template #icon><RefreshCw class="w-3 h-3" /></template>
          重连
        </n-button>
      </div>
    </div>

    <!-- XTerm Mount -->
    <div ref="termContainer" class="flex-1 min-h-0 p-2" style="background: var(--bg-terminal)"></div>
  </div>
</template>

<script setup lang="ts">
import { computed, nextTick, onActivated, onBeforeUnmount, onMounted, ref } from 'vue'
import { NButton } from 'naive-ui'
import { RefreshCw } from 'lucide-vue-next'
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

let term: Terminal | null = null
let fitAddon: FitAddon | null = null
let ws: WebSocket | null = null
let resizeObs: ResizeObserver | null = null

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
          term?.write('\r\n\x1b[36m[Server Master] 已恢复断线驻留会话\x1b[0m\r\n')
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
      background: '#080c14',
      foreground: '#e6edf3',
      cursor: '#38bdf8',
      selectionBackground: 'rgba(56,189,248,0.28)'
    }
  })
  fitAddon = new FitAddon()
  term.loadAddon(fitAddon)
  if (termContainer.value) {
    term.open(termContainer.value)
    fitAddon.fit()
  }

  const encoder = new TextEncoder()
  term.onData((data) => {
    if (ws && ws.readyState === WebSocket.OPEN) {
      ws.send(encoder.encode(data))
    }
  })

  resizeObs = new ResizeObserver(() => {
    if (!fitAddon || !term || !termContainer.value) return
    if (termContainer.value.clientWidth === 0 || termContainer.value.clientHeight === 0) return
    fitAddon.fit()
    if (ws && ws.readyState === WebSocket.OPEN) {
      ws.send(JSON.stringify({ type: 'resize', cols: term.cols, rows: term.rows }))
    }
  })
  if (termContainer.value) {
    resizeObs.observe(termContainer.value)
  }

  connectWS()
})

onActivated(() => {
  nextTick(() => {
    if (fitAddon && term && termContainer.value && termContainer.value.clientWidth > 0 && termContainer.value.clientHeight > 0) {
      fitAddon.fit()
      term.focus()
    }
  })
})

onBeforeUnmount(() => {
  resizeObs?.disconnect()
  if (ws) ws.close()
  term?.dispose()
})
</script>
