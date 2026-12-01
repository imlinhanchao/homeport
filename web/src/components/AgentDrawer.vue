<template>
  <div class="flex flex-col h-full min-h-0" style="background: var(--bg-surface)">
    <!-- Header Controls -->
    <div class="p-3 border-b space-y-2.5" style="border-color: var(--border-subtle)">
      <div class="flex items-center justify-between gap-2">
        <div class="flex items-center gap-2 text-sm font-semibold">
          <Bot class="w-4 h-4" style="color: var(--accent)" />
          <span>AI 运维助手</span>
        </div>
        <div class="flex items-center gap-1.5">
          <n-button size="tiny" secondary @click="newConversation">
            <template #icon><Plus class="w-3.5 h-3.5" /></template>
            新对话
          </n-button>
          <n-button v-if="closable" size="tiny" quaternary @click="emit('close')" title="收起助手" aria-label="收起助手">
            <template #icon><X class="w-3.5 h-3.5" /></template>
          </n-button>
        </div>
      </div>
      <div class="grid grid-cols-2 gap-2">
        <n-select
          v-model:value="safetyMode"
          size="small"
          :options="[
            { label: '智能分级 (只读放行)', value: 'smart' },
            { label: '严格步步确认', value: 'strict' },
            { label: '全自动 (+黑名单)', value: 'auto' }
          ]"
        />
        <n-select
          v-model:value="selectedProviderId"
          size="small"
          placeholder="默认模型"
          :options="providers.map((p) => ({ label: `${p.name} (${p.default_model})`, value: p.id }))"
        />
      </div>
    </div>

    <!-- Messages -->
    <div ref="msgBox" class="flex-1 min-h-0 overflow-y-auto p-3.5 space-y-3 text-sm">
      <div v-if="items.length === 0" class="py-6 space-y-3 text-center">
        <div class="w-10 h-10 rounded-xl mx-auto flex items-center justify-center" style="background: var(--accent-soft); color: var(--accent)">
          <Sparkles class="w-5 h-5" />
        </div>
        <div class="text-sm font-medium">已自动关联当前服务器与终端上下文</div>
        <div class="text-xs" style="color: var(--text-muted)">选择常见排障任务快速开始，或直接输入运维问题</div>
        <div class="flex flex-wrap gap-1.5 justify-center pt-1">
          <button
            v-for="prompt in starterPrompts"
            :key="prompt"
            type="button"
            @click="sendQuick(prompt)"
            class="px-2.5 py-1.5 rounded-lg border text-xs cursor-pointer text-left"
            style="border-color: var(--border-subtle); background: var(--bg-elevated); color: var(--text-secondary)"
          >
            {{ prompt }}
          </button>
        </div>
      </div>

      <div v-for="(item, idx) in items" :key="idx" class="space-y-1.5">
        <div v-if="item.kind === 'user'" class="ml-6 p-3 rounded-xl text-sm" style="background: var(--accent-soft); color: var(--text-primary)">
          {{ item.text }}
        </div>

        <div
          v-else-if="item.kind === 'assistant'"
          class="p-3 rounded-xl space-y-2.5 border text-sm"
          style="background: var(--bg-elevated); border-color: var(--border-subtle)"
        >
          <div class="whitespace-pre-wrap leading-relaxed">{{ item.text }}</div>
          <div v-for="(cmd, cidx) in extractBashBlocks(item.text)" :key="cidx" class="ops-code-block space-y-2">
            <pre class="overflow-x-auto whitespace-pre-wrap">{{ cmd }}</pre>
            <div class="flex justify-end">
              <n-button size="tiny" type="primary" @click="emit('insert-command', cmd)">填入终端</n-button>
            </div>
          </div>
        </div>

        <details
          v-else-if="item.kind === 'tool'"
          class="p-2.5 rounded-lg border mono text-xs"
          style="border-color: var(--border-subtle); background: var(--bg-elevated); color: var(--text-secondary)"
        >
          <summary class="flex items-center gap-1.5 font-semibold cursor-pointer" style="color: var(--accent)">
            <Wrench class="w-3.5 h-3.5 shrink-0" />
            <span class="truncate">{{ item.tool }}</span>
          </summary>
          <div v-if="item.args" class="mt-1.5 break-all opacity-80">{{ item.args }}</div>
          <pre v-if="item.output" class="mt-2 max-h-40 overflow-auto whitespace-pre-wrap">{{ item.output }}</pre>
        </details>

        <div
          v-else-if="item.kind === 'approval'"
          class="p-3.5 rounded-xl border space-y-2.5"
          style="border-color: var(--warn); background: var(--warn-soft)"
        >
          <div class="flex items-center gap-1.5 text-xs font-semibold" style="color: var(--warn)">
            <TriangleAlert class="w-4 h-4 shrink-0" />
            <span>需要确认执行变更命令</span>
          </div>
          <div class="text-xs" style="color: var(--text-secondary)">{{ item.approval.risk_reason }}</div>
          <n-input v-model:value="item.editableCommand" type="textarea" :rows="2" class="mono text-xs" :disabled="item.resolved" />
          <div v-if="!item.resolved" class="flex justify-end gap-2">
            <n-button size="small" @click="resolveApproval(item, 'reject')">拒绝</n-button>
            <n-button size="small" type="warning" @click="resolveApproval(item, 'approve')">批准执行</n-button>
          </div>
          <div v-else class="text-xs mono" style="color: var(--text-muted)">已处理: {{ item.resolvedStatus }}</div>
        </div>

        <div
          v-else-if="item.kind === 'error'"
          class="p-2.5 rounded-lg text-xs border"
          style="border-color: var(--crit); background: var(--crit-soft); color: var(--crit)"
        >
          {{ item.text }}
        </div>
      </div>
    </div>

    <!-- Input Box -->
    <div class="p-3 border-t flex gap-2" style="border-color: var(--border-subtle)">
      <n-input
        v-model:value="inputText"
        type="textarea"
        :autosize="{ minRows: 1, maxRows: 4 }"
        placeholder="输入排障需求或命令意图... (Enter 发送)"
        @keydown.enter.exact.prevent="sendMessage"
      />
      <n-button type="primary" size="small" :loading="streaming" @click="sendMessage" aria-label="发送消息">
        <template #icon><Send class="w-3.5 h-3.5" /></template>
      </n-button>
    </div>
  </div>
</template>

<script setup lang="ts">
import { computed, nextTick, onMounted, ref } from 'vue'
import { NButton, NInput, NSelect } from 'naive-ui'
import { Bot, Plus, Send, Sparkles, TriangleAlert, Wrench, X } from 'lucide-vue-next'
import { apiFetch, postSSE } from '@/api/client'
import { detectServerOS, useAppStore } from '@/stores/app'

const props = defineProps<{
  serverId: string
  terminalSessionId?: string
  closable?: boolean
}>()

const emit = defineEmits<{
  (e: 'insert-command', cmd: string): void
  (e: 'close'): void
}>()

const store = useAppStore()
const starterPrompts = computed(() => {
  const os = detectServerOS(store.servers.find((s) => s.id === props.serverId))
  if (os === 'windows') {
    return [
      '查看占用内存与 CPU 最高的 Top 15 进程',
      '检查磁盘驱动器空间与已停止的自启动服务',
      '排查当前 TCP 监听端口和最近系统事件日志'
    ]
  }
  if (os === 'darwin') {
    return [
      '检查 macOS 内存压力 (vm_stat) 与高占用进程',
      '检查 APFS 磁盘空间与 TCP 监听端口',
      '查看 launchctl 运行中的服务状态'
    ]
  }
  return [
    '查看占用 CPU / 内存最高的 Top 10 进程',
    '检查系统磁盘与 inode 空间使用情况',
    '排查最近失败的 systemd 服务和系统日志'
  ]
})

const msgBox = ref<HTMLElement>()
const providers = ref<any[]>([])
const selectedProviderId = ref<string | null>(null)
const safetyMode = ref<'smart' | 'strict' | 'auto'>('smart')
const conversationId = ref('')
const inputText = ref('')
const streaming = ref(false)
const items = ref<any[]>([])

function scrollToBottom() {
  nextTick(() => {
    if (msgBox.value) msgBox.value.scrollTop = msgBox.value.scrollHeight
  })
}

function extractBashBlocks(text: string): string[] {
  const regex = /```(?:bash|sh|shell|zsh|powershell|pwsh|ps1|cmd|bat)?\r?\n([\s\S]*?)```/gi
  const out: string[] = []
  let m: RegExpExecArray | null
  while ((m = regex.exec(text)) !== null) {
    const code = m[1].trim()
    if (code) out.push(code)
  }
  return out
}

async function ensureConversation() {
  if (conversationId.value) return conversationId.value
  const conv = await apiFetch<{ id: string }>('/api/v1/agent/conversations', {
    method: 'POST',
    body: JSON.stringify({
      title: 'Workspace Assistant',
      server_id: props.serverId,
      provider_id: selectedProviderId.value || '',
      safety_mode: safetyMode.value
    })
  })
  conversationId.value = conv.id
  return conv.id
}

function newConversation() {
  conversationId.value = ''
  items.value = []
}

function handleSSEEvent(event: string, data: any) {
  if (event === 'delta') {
    const last = items.value[items.value.length - 1]
    if (last && last.kind === 'assistant') {
      last.text += data.text || ''
    } else {
      items.value.push({ kind: 'assistant', text: data.text || '' })
    }
  } else if (event === 'tool_call') {
    items.value.push({ kind: 'tool', callId: data.call_id, tool: data.tool, args: data.arguments, output: '' })
  } else if (event === 'tool_result') {
    const target = [...items.value].reverse().find((i) => i.kind === 'tool' && i.callId === data.call_id)
    if (target) target.output = data.output
    else items.value.push({ kind: 'tool', callId: data.call_id, tool: data.tool, args: '', output: data.output })
  } else if (event === 'approval_required') {
    items.value.push({
      kind: 'approval',
      approval: data,
      editableCommand: data.command,
      resolved: false,
      resolvedStatus: ''
    })
  } else if (event === 'error') {
    items.value.push({ kind: 'error', text: data.message || 'Agent 执行出错' })
  }
  scrollToBottom()
}

function sendQuick(text: string) {
  inputText.value = text
  sendMessage()
}

async function sendMessage() {
  const txt = inputText.value.trim()
  if (!txt || streaming.value) return
  inputText.value = ''
  items.value.push({ kind: 'user', text: txt })
  scrollToBottom()
  streaming.value = true
  try {
    const cid = await ensureConversation()
    await postSSE(
      `/api/v1/agent/conversations/${cid}/chat`,
      {
        message: txt,
        server_id: props.serverId,
        provider_id: selectedProviderId.value || '',
        safety_mode: safetyMode.value,
        terminal_session_id: props.terminalSessionId || ''
      },
      { onEvent: handleSSEEvent }
    )
  } catch (e: any) {
    items.value.push({ kind: 'error', text: e.message })
  } finally {
    streaming.value = false
    scrollToBottom()
  }
}

async function resolveApproval(item: any, action: 'approve' | 'reject') {
  item.resolved = true
  item.resolvedStatus = action
  streaming.value = true
  try {
    await postSSE(
      `/api/v1/agent/approvals/${item.approval.id}`,
      { action, modified_command: item.editableCommand },
      { onEvent: handleSSEEvent }
    )
  } catch (e: any) {
    items.value.push({ kind: 'error', text: e.message })
  } finally {
    streaming.value = false
    scrollToBottom()
  }
}

onMounted(async () => {
  providers.value = await apiFetch('/api/v1/llm-providers').catch(() => [])
  const def = providers.value.find((p) => p.is_default) || providers.value[0]
  if (def) selectedProviderId.value = def.id
})
</script>
