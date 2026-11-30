<template>
  <div class="flex flex-col h-full min-h-0" style="background: var(--bg-surface)">
    <!-- Header Controls -->
    <div class="p-3 border-b space-y-2" style="border-color: var(--border-subtle)">
      <div class="flex items-center justify-between">
        <div class="flex items-center gap-2 text-sm font-semibold">
          <Bot class="w-4 h-4 text-sky-400" />
          <span>Linux AI Agent</span>
        </div>
        <n-button size="tiny" quaternary @click="newConversation">新对话</n-button>
      </div>
      <div class="grid grid-cols-2 gap-2">
        <n-select
          v-model:value="safetyMode"
          size="tiny"
          :options="[
            { label: '智能分级 (只读放行)', value: 'smart' },
            { label: '严格步步确认', value: 'strict' },
            { label: '全自动 (+黑名单)', value: 'auto' }
          ]"
        />
        <n-select
          v-model:value="selectedProviderId"
          size="tiny"
          placeholder="默认模型"
          :options="providers.map((p) => ({ label: `${p.name} (${p.default_model})`, value: p.id }))"
        />
      </div>
    </div>

    <!-- Messages -->
    <div ref="msgBox" class="flex-1 min-h-0 overflow-y-auto p-3 space-y-3 text-xs">
      <div v-if="items.length === 0" class="py-8 text-center space-y-2" style="color: var(--text-muted)">
        <div>已自动注入当前服务器状态与终端现场上下文。</div>
        <div>你可以让我排查负载、分析日志或生成运维命令。</div>
      </div>

      <div v-for="(item, idx) in items" :key="idx" class="space-y-1.5">
        <div v-if="item.kind === 'user'" class="ml-6 p-2.5 rounded-lg" style="background: var(--accent-soft)">
          {{ item.text }}
        </div>

        <div v-else-if="item.kind === 'assistant'" class="p-2.5 rounded-lg space-y-2 border" style="background: var(--bg-elevated); border-color: var(--border-subtle)">
          <div class="whitespace-pre-wrap leading-relaxed">{{ item.text }}</div>
          <div v-for="(cmd, cidx) in extractBashBlocks(item.text)" :key="cidx" class="p-2 rounded border space-y-1.5" style="background: #0a0e14; border-color: var(--border-strong)">
            <pre class="mono text-[11px] overflow-x-auto text-slate-200">{{ cmd }}</pre>
            <div class="flex justify-end">
              <n-button size="tiny" type="primary" secondary @click="emit('insert-command', cmd)">填入终端</n-button>
            </div>
          </div>
        </div>

        <div v-else-if="item.kind === 'tool'" class="p-2 rounded border mono text-[11px]" style="border-color: var(--border-subtle); color: var(--text-secondary)">
          <div class="font-semibold text-sky-400">⚙ {{ item.tool }}</div>
          <div v-if="item.args" class="truncate opacity-80">{{ item.args }}</div>
          <pre v-if="item.output" class="mt-1 max-h-36 overflow-auto whitespace-pre-wrap text-[11px]">{{ item.output }}</pre>
        </div>

        <div v-else-if="item.kind === 'approval'" class="p-3 rounded-lg border space-y-2" style="border-color: var(--warn); background: rgba(245,158,11,0.08)">
          <div class="font-semibold text-amber-400">⚠ 需要确认执行变更命令</div>
          <div class="text-[11px]" style="color: var(--text-secondary)">{{ item.approval.risk_reason }}</div>
          <n-input v-model:value="item.editableCommand" type="textarea" :rows="2" class="mono text-xs" :disabled="item.resolved" />
          <div v-if="!item.resolved" class="flex justify-end gap-2">
            <n-button size="tiny" @click="resolveApproval(item, 'reject')">拒绝</n-button>
            <n-button size="tiny" type="warning" @click="resolveApproval(item, 'approve')">批准执行</n-button>
          </div>
          <div v-else class="text-[11px] mono" style="color: var(--text-muted)">已处理: {{ item.resolvedStatus }}</div>
        </div>

        <div v-else-if="item.kind === 'error'" class="p-2 rounded text-red-400 border border-red-500/40">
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
      <n-button type="primary" size="small" :loading="streaming" @click="sendMessage">发送</n-button>
    </div>
  </div>
</template>

<script setup lang="ts">
import { nextTick, onMounted, ref } from 'vue'
import { NButton, NInput, NSelect } from 'naive-ui'
import { Bot } from 'lucide-vue-next'
import { apiFetch, postSSE } from '@/api/client'

const props = defineProps<{
  serverId: string
  terminalSessionId?: string
}>()

const emit = defineEmits<{
  (e: 'insert-command', cmd: string): void
}>()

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
  const regex = /```(?:bash|sh|shell)?\n([\s\S]*?)```/g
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
  if (streaming.value) return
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
