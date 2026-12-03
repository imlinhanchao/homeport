<template>
  <Transition name="quick-ai-slide">
    <div
      v-if="open"
      class="absolute bottom-2.5 left-2.5 right-2.5 z-20 pointer-events-none"
      @mousedown.stop
      @click.stop
    >
      <div
        class="pointer-events-auto max-w-3xl mx-auto rounded-xl border shadow-2xl backdrop-blur-md overflow-hidden"
        style="
          background: color-mix(in srgb, var(--bg-surface) 92%, transparent);
          border-color: var(--border-strong);
          box-shadow: 0 14px 36px rgba(0, 0, 0, 0.48);
        "
      >
        <!-- State: input / clarify / loading -->
        <div v-if="phase === 'input' || phase === 'clarify' || phase === 'loading'" class="p-2.5 space-y-2">
          <div
            v-if="phase === 'clarify' && suggestion?.explanation"
            class="px-2.5 py-1.5 rounded-lg text-xs flex items-start gap-2"
            style="background: var(--info-soft); color: var(--text-primary); border: 1px solid var(--info-border)"
          >
            <Sparkles class="w-3.5 h-3.5 shrink-0 mt-0.5" style="color: var(--info)" />
            <span class="leading-relaxed">{{ suggestion.explanation }}</span>
          </div>

          <div class="flex items-center gap-2">
            <div
              class="w-7 h-7 rounded-lg flex items-center justify-center shrink-0"
              style="background: var(--accent-soft); color: var(--accent)"
            >
              <span v-if="phase === 'loading'" class="quick-ai-spinner">
                <Loader2 class="w-4 h-4" />
              </span>
              <Sparkles v-else class="w-4 h-4" />
            </div>

            <input
              ref="inputRef"
              v-model="question"
              type="text"
              :disabled="phase === 'loading'"
              class="flex-1 min-w-0 bg-transparent border-0 outline-none text-sm placeholder:opacity-55"
              style="color: var(--text-primary)"
              :placeholder="
                phase === 'clarify'
                  ? '补充说明（例如指定服务名或路径）...'
                  : '用自然语言描述你想执行的命令或想查的问题...'
              "
              @keydown="onInputKeydown"
            />

            <span
              v-if="cwd"
              class="hidden sm:inline-flex items-center gap-1 px-2 py-0.5 rounded-md text-[11px] mono max-w-44 truncate shrink-0"
              style="background: var(--bg-elevated); color: var(--text-secondary); border: 1px solid var(--border-subtle)"
              :title="`当前工作目录: ${cwd}`"
            >
              <Folder class="w-3 h-3 shrink-0" style="color: var(--accent)" />
              <span class="truncate">{{ cwd }}</span>
            </span>

            <div v-if="phase === 'loading'" class="flex items-center gap-2 shrink-0">
              <span class="text-xs" style="color: var(--text-muted)">思考中...</span>
              <button
                type="button"
                class="px-2.5 py-1 rounded-lg text-xs font-medium cursor-pointer border"
                style="border-color: var(--border-strong); color: var(--text-secondary)"
                @click="cancelLoading"
              >
                取消
              </button>
            </div>
            <button
              v-else
              type="button"
              :disabled="!question.trim()"
              class="px-2.5 py-1 rounded-lg text-xs font-semibold cursor-pointer shrink-0 disabled:opacity-40 disabled:cursor-not-allowed flex items-center gap-1"
              style="background: var(--accent); color: var(--text-on-accent)"
              @click="submitQuestion"
            >
              <span>生成</span>
              <span class="opacity-75 text-[10px]">↵</span>
            </button>
          </div>

          <div
            class="flex flex-wrap items-center justify-between gap-2 px-1 text-[11px]"
            style="color: var(--text-muted)"
          >
            <div class="flex flex-wrap items-center gap-x-3 gap-y-1">
              <span><kbd class="quick-kbd">Enter</kbd> 生成单条命令</span>
              <span v-if="autoTriggered">
                <button
                  type="button"
                  class="hover:underline cursor-pointer"
                  style="color: var(--text-secondary)"
                  @click="sendRaw"
                >
                  <kbd class="quick-kbd">Shift+Enter</kbd> 原样发给终端
                </button>
              </span>
              <span><kbd class="quick-kbd">Esc</kbd> 返回终端</span>
            </div>
            <button
              type="button"
              class="hover:underline cursor-pointer flex items-center gap-1"
              style="color: var(--accent)"
              @click="escalateToAgent"
            >
              <span>转入深度排障</span>
              <ArrowUpRight class="w-3 h-3" />
            </button>
          </div>
        </div>

        <!-- State: review / executing -->
        <div
          v-else-if="(phase === 'review' || phase === 'executing') && suggestion"
          ref="reviewBoxRef"
          tabindex="0"
          class="p-3 space-y-2.5 outline-none"
          @keydown="onReviewKeydown"
        >
          <div class="flex flex-wrap items-center justify-between gap-2">
            <div class="flex items-center gap-2 min-w-0">
              <span
                class="px-2 py-0.5 rounded-md text-[11px] font-semibold shrink-0"
                :style="riskBadgeStyle(suggestion.risk_level)"
              >
                {{ riskLabel(suggestion.risk_level) }}
              </span>
              <span class="text-xs truncate" style="color: var(--text-secondary)" :title="suggestion.explanation">
                {{ suggestion.explanation }}
              </span>
            </div>
            <div class="flex items-center gap-2 text-[11px] mono shrink-0" style="color: var(--text-muted)">
              <span v-if="suggestion.cwd || cwd" class="hidden sm:inline truncate max-w-36" :title="suggestion.cwd || cwd">
                {{ suggestion.cwd || cwd }}
              </span>
              <span v-if="suggestion.model">{{ suggestion.model }}</span>
            </div>
          </div>

          <div
            class="flex items-center gap-2 px-3 py-2 rounded-lg border"
            style="background: var(--bg-terminal); border-color: var(--border-subtle)"
          >
            <code class="flex-1 min-w-0 text-xs sm:text-[13px] mono break-all select-all" style="color: var(--text-terminal)">
              {{ suggestion.command }}
            </code>
            <button
              type="button"
              class="p-1.5 rounded-md hover:opacity-100 opacity-75 cursor-pointer shrink-0"
              style="color: var(--text-secondary)"
              title="复制命令 (C)"
              aria-label="复制命令"
              @click="copyCommand"
            >
              <Check v-if="copied" class="w-3.5 h-3.5" style="color: var(--ok)" />
              <Copy v-else class="w-3.5 h-3.5" />
            </button>
          </div>

          <div
            v-if="suggestion.risk_level === 'blocked'"
            class="px-2.5 py-1.5 rounded-lg text-xs"
            style="background: var(--crit-soft); color: var(--crit)"
          >
            已拦截高危命令：{{ suggestion.risk_reason || '命中安全策略限制' }}
          </div>
          <div
            v-else-if="suggestion.risk_level === 'write' && suggestion.risk_reason"
            class="text-[11px] px-0.5"
            style="color: var(--warn)"
          >
            风险提示：{{ suggestion.risk_reason }}
          </div>

          <div class="flex flex-wrap items-center justify-between gap-2 pt-0.5">
            <div class="flex flex-wrap items-center gap-1.5">
              <button
                v-if="suggestion.risk_level !== 'blocked'"
                type="button"
                :disabled="!connected || phase === 'executing'"
                class="px-2.5 py-1 rounded-lg text-xs font-semibold cursor-pointer disabled:opacity-40 flex items-center gap-1"
                style="background: var(--accent); color: var(--text-on-accent)"
                @click="fillCommand"
              >
                <CornerDownLeft class="w-3.5 h-3.5" />
                <span>填入提示符</span>
                <kbd class="quick-kbd-dark">↵</kbd>
              </button>

              <button
                v-if="suggestion.risk_level !== 'blocked'"
                type="button"
                :disabled="phase === 'executing'"
                class="px-2.5 py-1 rounded-lg text-xs font-medium cursor-pointer border disabled:opacity-50 flex items-center gap-1.5"
                style="border-color: var(--border-strong); background: var(--bg-elevated); color: var(--text-primary)"
                @click="executeCommand"
              >
                <span v-if="phase === 'executing'" class="quick-ai-spinner">
                  <Loader2 class="w-3.5 h-3.5" />
                </span>
                <Play v-else class="w-3.5 h-3.5" style="color: var(--ok)" />
                <span>{{ phase === 'executing' ? '执行并解读中...' : '执行并解读' }}</span>
                <kbd class="quick-kbd">{{ isMac ? '⌘↵' : 'Ctrl+↵' }}</kbd>
              </button>

              <button
                type="button"
                :disabled="phase === 'executing'"
                class="px-2 py-1 rounded-lg text-xs cursor-pointer hover:opacity-100 opacity-80"
                style="color: var(--text-secondary)"
                @click="backToInput"
              >
                修改问题 <kbd class="quick-kbd">E</kbd>
              </button>
            </div>

            <div class="flex items-center gap-2 text-xs">
              <button
                type="button"
                class="hover:underline cursor-pointer flex items-center gap-1"
                style="color: var(--accent)"
                @click="escalateToAgent"
              >
                <span>深度排障</span>
                <ArrowUpRight class="w-3 h-3" />
              </button>
              <button
                type="button"
                class="px-2 py-1 rounded-lg cursor-pointer"
                style="color: var(--text-muted)"
                @click="handleClose"
              >
                Esc
              </button>
            </div>
          </div>
        </div>

        <!-- State: result -->
        <div
          v-else-if="phase === 'result' && execResult"
          ref="resultBoxRef"
          tabindex="0"
          class="p-3 space-y-2.5 outline-none"
          @keydown="onResultKeydown"
        >
          <div class="flex items-start justify-between gap-2">
            <div class="flex items-start gap-2 min-w-0">
              <Sparkles class="w-4 h-4 shrink-0 mt-0.5" style="color: var(--accent)" />
              <div class="min-w-0 space-y-1">
                <div v-if="execResult.explanation" class="text-xs sm:text-sm leading-relaxed whitespace-pre-wrap" style="color: var(--text-primary)">
                  {{ execResult.explanation }}
                </div>
                <div
                  v-else-if="execResult.explain_error"
                  class="text-xs flex flex-wrap items-center gap-2"
                  style="color: var(--warn)"
                >
                  <span>解读失败：{{ execResult.explain_error }}</span>
                  <button
                    type="button"
                    :disabled="retryingExplain"
                    class="px-2 py-0.5 rounded border text-[11px] font-medium cursor-pointer inline-flex items-center gap-1"
                    style="border-color: var(--warn); background: var(--warn-soft); color: var(--warn)"
                    @click="retryExplain"
                  >
                    <span v-if="retryingExplain" class="quick-ai-spinner">
                      <Loader2 class="w-3 h-3" />
                    </span>
                    <span>{{ retryingExplain ? '重试中...' : '仅重试解读 (R)' }}</span>
                  </button>
                </div>
              </div>
            </div>
            <span
              class="px-2 py-0.5 rounded text-[11px] mono shrink-0"
              :style="
                execResult.exit_code === 0
                  ? { background: 'var(--ok-soft)', color: 'var(--ok)' }
                  : { background: 'var(--crit-soft)', color: 'var(--crit)' }
              "
            >
              exit {{ execResult.exit_code }} · {{ execResult.duration_ms }}ms
            </span>
          </div>

          <details :open="execResult.exit_code !== 0 || !!execResult.explain_error" class="rounded-lg border" style="border-color: var(--border-subtle); background: var(--bg-terminal)">
            <summary class="px-2.5 py-1.5 text-[11px] mono cursor-pointer flex items-center justify-between gap-2" style="color: var(--text-secondary)">
              <span class="truncate">$ {{ execResult.command }}</span>
              <span v-if="execResult.truncated" class="shrink-0" style="color: var(--warn)">输出已截断</span>
            </summary>
            <pre
              class="px-2.5 pb-2.5 pt-1 text-xs mono max-h-44 overflow-auto whitespace-pre-wrap break-all"
              style="color: var(--text-terminal)"
            >{{ execResult.output || '(无输出)' }}</pre>
          </details>

          <div class="flex flex-wrap items-center justify-between gap-2 text-xs">
            <div class="flex flex-wrap items-center gap-1.5">
              <button
                v-if="connected"
                type="button"
                class="px-2.5 py-1 rounded-lg font-medium cursor-pointer flex items-center gap-1"
                style="background: var(--bg-elevated); color: var(--text-primary); border: 1px solid var(--border-strong)"
                @click="fillFromResult"
              >
                <CornerDownLeft class="w-3.5 h-3.5" />
                <span>填入提示符</span>
              </button>
              <button
                type="button"
                class="px-2.5 py-1 rounded-lg cursor-pointer"
                style="color: var(--text-secondary)"
                @click="askAgain"
              >
                再问一句
              </button>
            </div>
            <div class="flex items-center gap-2">
              <button
                type="button"
                class="hover:underline cursor-pointer flex items-center gap-1"
                style="color: var(--accent)"
                @click="escalateToAgent"
              >
                <span>深度排障</span>
                <ArrowUpRight class="w-3 h-3" />
              </button>
              <button type="button" class="px-2 py-1 rounded-lg cursor-pointer" style="color: var(--text-muted)" @click="handleClose">
                Esc 关闭
              </button>
            </div>
          </div>
        </div>

        <!-- State: error -->
        <div
          v-else-if="phase === 'error'"
          ref="errorBoxRef"
          tabindex="0"
          class="p-3 space-y-2 outline-none"
          @keydown.esc.prevent="handleClose"
        >
          <div class="flex items-start gap-2 text-xs" style="color: var(--crit)">
            <TriangleAlert class="w-4 h-4 shrink-0 mt-0.5" />
            <span class="leading-relaxed">{{ errorMsg }}</span>
          </div>
          <div class="flex items-center justify-between gap-2 text-xs">
            <div class="flex items-center gap-2">
              <button
                type="button"
                class="px-2.5 py-1 rounded-lg font-medium cursor-pointer"
                style="background: var(--accent); color: var(--text-on-accent)"
                @click="submitQuestion"
              >
                重试
              </button>
              <button
                type="button"
                class="px-2 py-1 rounded-lg cursor-pointer"
                style="color: var(--text-secondary)"
                @click="backToInput"
              >
                修改问题
              </button>
              <button
                v-if="autoTriggered && question.trim()"
                type="button"
                class="px-2 py-1 rounded-lg cursor-pointer"
                style="color: var(--text-secondary)"
                @click="sendRaw"
              >
                原样发给终端
              </button>
            </div>
            <button type="button" class="px-2 py-1 rounded-lg cursor-pointer" style="color: var(--text-muted)" @click="handleClose">
              Esc
            </button>
          </div>
        </div>
      </div>
    </div>
  </Transition>
</template>

<script setup lang="ts">
import { nextTick, onBeforeUnmount, ref, watch } from 'vue'
import { ArrowUpRight, Check, Copy, CornerDownLeft, Folder, Loader2, Play, Sparkles, TriangleAlert } from 'lucide-vue-next'
import { apiFetch } from '@/api/client'

type RiskLevel = 'readonly' | 'write' | 'blocked'
type Phase = 'input' | 'loading' | 'clarify' | 'review' | 'executing' | 'result' | 'error'

interface QuickSuggestion {
  command: string
  explanation: string
  risk_level: RiskLevel
  risk_reason: string
  needs_clarification: boolean
  provider_id: string
  provider_name: string
  model: string
  cwd?: string
}

interface QuickExecResult {
  command: string
  output: string
  exit_code: number
  truncated: boolean
  duration_ms: number
  explanation?: string
  explain_error?: string
  provider_id?: string
  model?: string
}

const props = defineProps<{
  open: boolean
  serverId: string
  terminalSessionId?: string
  cwd?: string
  initialText?: string
  autoTriggered?: boolean
  connected: boolean
}>()

const emit = defineEmits<{
  (e: 'close'): void
  (e: 'fill-command', cmd: string): void
  (e: 'send-raw', text: string): void
  (e: 'escalate', prompt: string): void
}>()

const isMac = typeof navigator !== 'undefined' && /Mac|iPhone|iPad/i.test(navigator.platform || navigator.userAgent)

const phase = ref<Phase>('input')
const question = ref('')
const suggestion = ref<QuickSuggestion | null>(null)
const execResult = ref<QuickExecResult | null>(null)
const errorMsg = ref('')
const copied = ref(false)
const retryingExplain = ref(false)

const inputRef = ref<HTMLInputElement>()
const reviewBoxRef = ref<HTMLElement>()
const resultBoxRef = ref<HTMLElement>()
const errorBoxRef = ref<HTMLElement>()

let activeAbort: AbortController | null = null
let copyTimer: number | undefined

function abortPending() {
  if (activeAbort) {
    activeAbort.abort()
    activeAbort = null
  }
}

function focusInputEnd() {
  nextTick(() => {
    const el = inputRef.value
    if (!el) return
    el.focus()
    const len = el.value.length
    el.setSelectionRange(len, len)
  })
}

watch(
  () => props.open,
  (isOpen) => {
    abortPending()
    if (isOpen) {
      phase.value = 'input'
      question.value = props.initialText || ''
      suggestion.value = null
      execResult.value = null
      errorMsg.value = ''
      copied.value = false
      retryingExplain.value = false
      focusInputEnd()
    }
  }
)

function riskLabel(level: RiskLevel) {
  if (level === 'readonly') return '只读'
  if (level === 'blocked') return '高危拦截'
  return '写操作'
}

function riskBadgeStyle(level: RiskLevel) {
  if (level === 'readonly') return { background: 'var(--ok-soft)', color: 'var(--ok)' }
  if (level === 'blocked') return { background: 'var(--crit-soft)', color: 'var(--crit)' }
  return { background: 'var(--warn-soft)', color: 'var(--warn)' }
}

function handleClose() {
  abortPending()
  emit('close')
}

function cancelLoading() {
  abortPending()
  phase.value = 'input'
  focusInputEnd()
}

function backToInput() {
  abortPending()
  phase.value = 'input'
  focusInputEnd()
}

function askAgain() {
  abortPending()
  question.value = ''
  suggestion.value = null
  execResult.value = null
  phase.value = 'input'
  focusInputEnd()
}

function sendRaw() {
  const raw = question.value
  abortPending()
  emit('send-raw', raw)
}

function onInputKeydown(ev: KeyboardEvent) {
  if (ev.isComposing || ev.keyCode === 229) return
  if (ev.key === 'Escape') {
    ev.preventDefault()
    handleClose()
    return
  }
  if (ev.key === 'Enter') {
    ev.preventDefault()
    if (ev.shiftKey && props.autoTriggered && question.value.trim()) {
      sendRaw()
    } else {
      submitQuestion()
    }
  }
}

async function submitQuestion() {
  const q = question.value.trim()
  if (!q || phase.value === 'loading') return
  abortPending()
  const ctrl = new AbortController()
  activeAbort = ctrl
  phase.value = 'loading'
  errorMsg.value = ''

  try {
    const res = await apiFetch<QuickSuggestion>('/api/v1/ai/quick-command', {
      method: 'POST',
      signal: ctrl.signal,
      body: JSON.stringify({
        server_id: props.serverId,
        question: q,
        cwd: props.cwd || '',
        terminal_session_id: props.terminalSessionId || ''
      })
    })
    if (ctrl.signal.aborted) return
    suggestion.value = res
    if (res.needs_clarification || !res.command) {
      phase.value = 'clarify'
      focusInputEnd()
    } else {
      phase.value = 'review'
      nextTick(() => reviewBoxRef.value?.focus())
    }
  } catch (e: any) {
    if (ctrl.signal.aborted || e?.name === 'AbortError') return
    errorMsg.value = e?.message || '生成命令失败'
    phase.value = 'error'
    nextTick(() => errorBoxRef.value?.focus())
  } finally {
    if (activeAbort === ctrl) activeAbort = null
  }
}

function fillCommand() {
  if (!suggestion.value || suggestion.value.risk_level === 'blocked' || !suggestion.value.command) return
  emit('fill-command', suggestion.value.command)
}

function fillFromResult() {
  if (!execResult.value?.command) return
  emit('fill-command', execResult.value.command)
}

async function copyCommand() {
  const cmd = suggestion.value?.command
  if (!cmd) return
  try {
    await navigator.clipboard.writeText(cmd)
    copied.value = true
    window.clearTimeout(copyTimer)
    copyTimer = window.setTimeout(() => {
      copied.value = false
    }, 1500)
  } catch {
    // ignore clipboard failures
  }
}

async function executeCommand() {
  if (!suggestion.value?.command || suggestion.value.risk_level === 'blocked' || phase.value === 'executing') return
  abortPending()
  const ctrl = new AbortController()
  activeAbort = ctrl
  phase.value = 'executing'

  try {
    const res = await apiFetch<QuickExecResult>('/api/v1/ai/quick-execute', {
      method: 'POST',
      signal: ctrl.signal,
      body: JSON.stringify({
        server_id: props.serverId,
        command: suggestion.value.command,
        cwd: suggestion.value.cwd || props.cwd || '',
        question: question.value.trim(),
        provider_id: suggestion.value.provider_id || '',
        model: suggestion.value.model || '',
        explain: true
      })
    })
    if (ctrl.signal.aborted) return
    execResult.value = res
    phase.value = 'result'
    nextTick(() => resultBoxRef.value?.focus())
  } catch (e: any) {
    if (ctrl.signal.aborted || e?.name === 'AbortError') return
    errorMsg.value = e?.message || '命令执行失败'
    phase.value = 'error'
    nextTick(() => errorBoxRef.value?.focus())
  } finally {
    if (activeAbort === ctrl) activeAbort = null
  }
}

async function retryExplain() {
  if (!execResult.value || retryingExplain.value) return
  abortPending()
  const ctrl = new AbortController()
  activeAbort = ctrl
  retryingExplain.value = true

  try {
    const res = await apiFetch<{ explanation: string; provider_id: string; model: string }>('/api/v1/ai/quick-explain', {
      method: 'POST',
      signal: ctrl.signal,
      body: JSON.stringify({
        server_id: props.serverId,
        question: question.value.trim(),
        command: execResult.value.command,
        output: execResult.value.output,
        exit_code: execResult.value.exit_code,
        truncated: execResult.value.truncated,
        provider_id: suggestion.value?.provider_id || execResult.value.provider_id || '',
        model: suggestion.value?.model || execResult.value.model || ''
      })
    })
    if (ctrl.signal.aborted) return
    execResult.value = {
      ...execResult.value,
      explanation: res.explanation,
      explain_error: undefined,
      provider_id: res.provider_id,
      model: res.model
    }
  } catch (e: any) {
    if (ctrl.signal.aborted || e?.name === 'AbortError') return
    execResult.value = {
      ...execResult.value,
      explain_error: e?.message || '重试解读失败'
    }
  } finally {
    retryingExplain.value = false
    if (activeAbort === ctrl) activeAbort = null
  }
}

function onReviewKeydown(ev: KeyboardEvent) {
  if (ev.key === 'Escape') {
    ev.preventDefault()
    handleClose()
    return
  }
  if ((ev.metaKey || ev.ctrlKey) && ev.key === 'Enter') {
    ev.preventDefault()
    executeCommand()
    return
  }
  if (ev.key === 'Enter' && !ev.metaKey && !ev.ctrlKey && !ev.altKey && !ev.shiftKey) {
    if (ev.target instanceof HTMLButtonElement) return
    ev.preventDefault()
    fillCommand()
    return
  }
  if (!ev.metaKey && !ev.ctrlKey && !ev.altKey) {
    const k = ev.key.toLowerCase()
    if (k === 'c') {
      ev.preventDefault()
      copyCommand()
    } else if (k === 'e') {
      ev.preventDefault()
      backToInput()
    }
  }
}

function onResultKeydown(ev: KeyboardEvent) {
  if (ev.key === 'Escape') {
    ev.preventDefault()
    handleClose()
    return
  }
  if (!ev.metaKey && !ev.ctrlKey && !ev.altKey && ev.key.toLowerCase() === 'r' && execResult.value?.explain_error) {
    ev.preventDefault()
    retryExplain()
    return
  }
  if (ev.key === 'Enter' && !ev.metaKey && !ev.ctrlKey && !ev.altKey && !ev.shiftKey) {
    if (ev.target instanceof HTMLButtonElement || (ev.target as HTMLElement)?.tagName === 'SUMMARY') return
    ev.preventDefault()
    fillFromResult()
  }
}

function escalateToAgent() {
  const parts: string[] = []
  const q = question.value.trim()
  if (q) parts.push(`我在终端里问：${q}`)
  if (props.cwd) parts.push(`当前工作目录：${props.cwd}`)
  if (suggestion.value?.command) parts.push(`建议命令：\`${suggestion.value.command}\``)
  if (execResult.value) {
    parts.push(`已执行退出码：${execResult.value.exit_code}`)
    const out = (execResult.value.output || '').trim()
    if (out) {
      const excerpt = out.length > 1200 ? out.slice(0, 1200) + '\n...(已截断)' : out
      parts.push(`执行输出：\n\`\`\`text\n${excerpt}\n\`\`\``)
    }
  }
  parts.push(parts.length > 0 ? '请基于以上信息继续协助我排查或处理。' : '请协助我排查当前终端遇到的问题。')
  abortPending()
  emit('escalate', parts.join('\n\n'))
}

onBeforeUnmount(() => {
  abortPending()
  window.clearTimeout(copyTimer)
})
</script>

<style scoped>
.quick-kbd {
  display: inline-flex;
  align-items: center;
  padding: 0 4px;
  border-radius: 4px;
  font-family: var(--font-mono);
  font-size: 10px;
  line-height: 1.5;
  border: 1px solid var(--border-subtle);
  background: var(--bg-elevated);
  color: var(--text-secondary);
}

.quick-kbd-dark {
  display: inline-flex;
  align-items: center;
  padding: 0 4px;
  border-radius: 4px;
  font-family: var(--font-mono);
  font-size: 10px;
  line-height: 1.5;
  background: rgba(0, 0, 0, 0.18);
}

.quick-ai-slide-enter-active,
.quick-ai-slide-leave-active {
  transition: opacity var(--duration-fast) var(--ease-out), transform var(--duration-fast) var(--ease-out);
}

.quick-ai-slide-enter-from,
.quick-ai-slide-leave-to {
  opacity: 0;
  transform: translateY(8px);
}
</style>
