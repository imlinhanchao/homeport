<template>
  <div class="flex flex-col h-full min-h-0" @keydown="onPaneKeydown">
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
        <button
          type="button"
          class="hidden md:inline-flex items-center gap-1 px-2 py-0.5 rounded text-[11px] border cursor-pointer transition-colors"
          :style="
            autoIntercept
              ? { borderColor: 'var(--accent-border)', background: 'var(--accent-soft)', color: 'var(--accent)' }
              : { borderColor: 'var(--border-subtle)', background: 'transparent', color: 'var(--text-muted)' }
          "
          title="在空白提示符直接输入中文或「？」自动唤起终端单命令 AI"
          @click="toggleAutoIntercept"
        >
          <span>中文直输</span>
        </button>
        <n-button
          size="tiny"
          :type="quickAiOpen ? 'primary' : 'default'"
          :secondary="!quickAiOpen"
          :title="`终端单命令 AI (${isMac ? '⌘I' : 'Alt+I'})`"
          @click="toggleQuickAI"
        >
          <template #icon><Sparkles class="w-3 h-3" /></template>
          <span class="hidden sm:inline">终端 AI</span>
        </n-button>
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
    <div class="relative flex-1 min-h-0 px-2 sm:px-2.5 py-1.5 flex flex-col overflow-hidden" style="background: var(--bg-terminal)">
      <div ref="termContainer" class="flex-1 min-h-0 w-full h-full overflow-hidden"></div>
      <TerminalQuickAI
        :open="quickAiOpen"
        :server-id="serverId"
        :terminal-session-id="sessionId"
        :cwd="currentCwd"
        :initial-text="quickAiInitial"
        :auto-triggered="quickAiAuto"
        :connected="connected"
        @close="closeQuickAI"
        @fill-command="fillCommand"
        @send-raw="sendRawFromQuickAI"
        @escalate="handleEscalate"
      />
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

    <!-- Terminal System Metrics Bar -->
    <TerminalMetricsBar :server-id="serverId" />

    <!-- Mobile / Tablet Virtual Key Bar (bottom thumb zone) -->
    <div
      class="lg:hidden px-2 py-1.5 border-t flex items-center gap-1.5 overflow-x-auto no-scrollbar shrink-0"
      style="background: var(--bg-terminal); border-color: rgba(255, 255, 255, 0.08)"
    >
      <n-button
        size="tiny"
        :type="quickAiOpen ? 'primary' : 'default'"
        :secondary="!quickAiOpen"
        class="shrink-0"
        @click="toggleQuickAI"
      >
        <template #icon><Sparkles class="w-3 h-3" /></template>
        AI
      </n-button>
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
import { RefreshCw, Sparkles, Unplug } from 'lucide-vue-next'
import { Terminal } from '@xterm/xterm'
import { FitAddon } from '@xterm/addon-fit'
import { apiFetch, getAccessToken } from '@/api/client'
import { detectServerOS, useAppStore } from '@/stores/app'
import TerminalQuickAI from '@/components/TerminalQuickAI.vue'
import TerminalMetricsBar from '@/components/TerminalMetricsBar.vue'

const props = defineProps<{
  serverId: string
  initialSessionId?: string
}>()

const emit = defineEmits<{
  (e: 'session-ready', sessionId: string): void
  (e: 'escalate-to-agent', prompt: string): void
}>()

const AUTO_INTERCEPT_KEY = 'homeport_quick_ai_auto'
const isMac = typeof navigator !== 'undefined' && /Mac|iPhone|iPad/i.test(navigator.platform || navigator.userAgent)

const store = useAppStore()
const termContainer = ref<HTMLElement>()
const connected = ref(false)
const sessionId = ref(props.initialSessionId || '')
const snippets = ref<Array<{ id: string; name: string; category: string; content: string }>>([])

const quickAiOpen = ref(false)
const quickAiInitial = ref('')
const quickAiAuto = ref(false)
const currentCwd = ref('')
const autoIntercept = ref(
  typeof localStorage !== 'undefined' ? localStorage.getItem(AUTO_INTERCEPT_KEY) !== 'false' : true
)

let lineEmpty = true
let suppressAutoOnLine = false
let oscPromptSupported = false
let oscAtPrompt = false

function toggleAutoIntercept() {
  autoIntercept.value = !autoIntercept.value
  if (typeof localStorage !== 'undefined') {
    localStorage.setItem(AUTO_INTERCEPT_KEY, String(autoIntercept.value))
  }
}

function isAlternateBuffer(): boolean {
  return term?.buffer.active.type === 'alternate'
}

function atEmptyPrompt(): boolean {
  return !isAlternateBuffer() && !suppressAutoOnLine && lineEmpty && (!oscPromptSupported || oscAtPrompt)
}

function openQuickAI(initial = '', auto = false) {
  quickAiInitial.value = initial
  quickAiAuto.value = auto
  quickAiOpen.value = true
}

function closeQuickAI() {
  quickAiOpen.value = false
  quickAiInitial.value = ''
  quickAiAuto.value = false
  nextTick(() => term?.focus())
}

function toggleQuickAI() {
  if (quickAiOpen.value) closeQuickAI()
  else openQuickAI('', false)
}

function onPaneKeydown(ev: KeyboardEvent) {
  if (!quickAiOpen.value) return
  const isTrigger = isMac
    ? ev.metaKey && !ev.ctrlKey && !ev.altKey && !ev.shiftKey
    : ev.altKey && !ev.ctrlKey && !ev.metaKey && !ev.shiftKey
  if (isTrigger && ev.key.toLowerCase() === 'i') {
    ev.preventDefault()
    closeQuickAI()
  }
}

function trackSentInput(text: string) {
  if (!text) return
  if (text.endsWith('\r') || text.endsWith('\n') || text === '\x03') {
    lineEmpty = true
    suppressAutoOnLine = false
  } else if (text === '\x15') {
    lineEmpty = true
  } else {
    lineEmpty = false
  }
}

function fillCommand(cmd: string) {
  const clean = cmd.replace(/[\r\n]+$/g, '')
  if (!clean || /[\x00-\x1f\x7f]/.test(clean)) return
  const payload = term?.modes.bracketedPasteMode ? `\x1b[200~${clean}\x1b[201~` : clean
  sendCommand(payload)
  lineEmpty = false
  closeQuickAI()
}

function sendRawFromQuickAI(text: string) {
  suppressAutoOnLine = true
  lineEmpty = false
  closeQuickAI()
  sendCommand(text)
}

function handleEscalate(prompt: string) {
  closeQuickAI()
  emit('escalate-to-agent', prompt)
}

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
let pingTimer: number | null = null
let reconnectTimer: number | null = null
let autoReconnectAttempts = 0
let intentionalClose = false
let processExited = false

function clearWsTimers() {
  if (pingTimer !== null) {
    window.clearInterval(pingTimer)
    pingTimer = null
  }
  if (reconnectTimer !== null) {
    window.clearTimeout(reconnectTimer)
    reconnectTimer = null
  }
}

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
    trackSentInput(text)
    const encoder = new TextEncoder()
    ws.send(encoder.encode(text))
    term?.focus()
  }
}

defineExpose({
  sendCommand,
  fillCommand,
  openQuickAI,
  getSessionId: () => sessionId.value
})

function connectWS() {
  if (!term) return
  clearWsTimers()
  if (ws) {
    const prev = ws
    ws = null
    prev.close()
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
    if (ws !== socket) return
    connected.value = true
    autoReconnectAttempts = 0
    processExited = false
    pingTimer = window.setInterval(() => {
      if (ws === socket && socket.readyState === WebSocket.OPEN) {
        socket.send(JSON.stringify({ type: 'ping' }))
      }
    }, 25000)
  }

  socket.onmessage = (ev) => {
    if (ws !== socket) return
    if (ev.data instanceof ArrayBuffer) {
      const text = decoder.decode(new Uint8Array(ev.data), { stream: true })
      if (text) term?.write(text)
      return
    }
    try {
      const msg = JSON.parse(String(ev.data))
      if (msg.type === 'pong') {
        return
      } else if (msg.type === 'session') {
        sessionId.value = msg.session_id
        emit('session-ready', msg.session_id)
        if (msg.resumed) {
          term?.write('\r\n\x1b[36m[Homeport] 已恢复断线驻留会话\x1b[0m\r\n')
        }
      } else if (msg.type === 'error') {
        term?.write(`\r\n\x1b[31m[SSH Error] ${msg.message}\x1b[0m\r\n`)
      } else if (msg.type === 'exit') {
        processExited = true
        term?.write(`\r\n\x1b[33m[Process exited with code ${msg.code}]\x1b[0m\r\n`)
        connected.value = false
      }
    } catch {
      term?.write(String(ev.data))
    }
  }

  socket.onclose = () => {
    if (ws !== socket) return
    ws = null
    clearWsTimers()
    if (!intentionalClose && !processExited && sessionId.value && autoReconnectAttempts < 3) {
      autoReconnectAttempts++
      const delay = 1000 * autoReconnectAttempts
      reconnectTimer = window.setTimeout(() => {
        reconnectTimer = null
        connectWS()
      }, delay)
      return
    }
    connected.value = false
  }
}

function onVisibilityChange() {
  if (typeof document === 'undefined' || document.visibilityState !== 'visible') return
  if (intentionalClose || processExited) return
  if (ws && ws.readyState === WebSocket.OPEN) {
    ws.send(JSON.stringify({ type: 'ping' }))
  } else if (!connected.value || !ws) {
    autoReconnectAttempts = 0
    connectWS()
  }
}

function reconnect() {
  lineEmpty = true
  suppressAutoOnLine = false
  oscPromptSupported = false
  oscAtPrompt = false
  currentCwd.value = ''
  quickAiOpen.value = false
  intentionalClose = false
  processExited = false
  autoReconnectAttempts = 0
  connectWS()
}

function decodeOsc7Path(data: string): string {
  const trimmed = data.trim()
  if (!trimmed) return ''
  if (trimmed.startsWith('file://')) {
    try {
      const url = new URL(trimmed)
      return decodeURIComponent(url.pathname || '')
    } catch {
      return ''
    }
  }
  return trimmed.startsWith('/') ? trimmed : ''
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
  term.parser.registerOscHandler(7, (data) => {
    const nextPath = decodeOsc7Path(data)
    if (nextPath) currentCwd.value = nextPath
    return false
  })
  term.parser.registerOscHandler(133, (data) => {
    const code = data.split(';')[0]
    if (code === 'A' || code === 'B') {
      oscPromptSupported = true
      oscAtPrompt = true
      lineEmpty = true
      suppressAutoOnLine = false
    } else if (code === 'C' || code === 'D') {
      oscAtPrompt = false
    }
    return false
  })

  term.attachCustomKeyEventHandler((ev) => {
    if (ev.type !== 'keydown') return true
    const isTrigger = isMac
      ? ev.metaKey && !ev.ctrlKey && !ev.altKey && !ev.shiftKey
      : ev.altKey && !ev.ctrlKey && !ev.metaKey && !ev.shiftKey
    if (isTrigger && ev.key.toLowerCase() === 'i') {
      ev.preventDefault()
      toggleQuickAI()
      return false
    }
    return true
  })

  term.onData((data) => {
    if (quickAiOpen.value) return
    if (
      connected.value &&
      autoIntercept.value &&
      atEmptyPrompt() &&
      data.length > 0 &&
      !/[\x00-\x1f\x7f]/.test(data) &&
      (/^[\u4e00-\u9fff]/.test(data) || data.startsWith('？'))
    ) {
      const initial = data.startsWith('？') ? data.slice(1).trimStart() : data
      openQuickAI(initial, true)
      return
    }
    if (ws && ws.readyState === WebSocket.OPEN) {
      trackSentInput(data)
      ws.send(encoder.encode(data))
    }
  })

  resizeObs = new ResizeObserver(() => {
    safeFit()
  })
  if (termContainer.value) {
    resizeObs.observe(termContainer.value)
  }

  if (typeof document !== 'undefined') {
    document.addEventListener('visibilitychange', onVisibilityChange)
  }

  connectWS()
})

onActivated(() => {
  nextTick(() => safeFit(true))
})

onBeforeUnmount(() => {
  intentionalClose = true
  if (typeof document !== 'undefined') {
    document.removeEventListener('visibilitychange', onVisibilityChange)
  }
  clearWsTimers()
  if (fitRaf) cancelAnimationFrame(fitRaf)
  resizeObs?.disconnect()
  if (ws) ws.close()
  term?.dispose()
})
</script>
