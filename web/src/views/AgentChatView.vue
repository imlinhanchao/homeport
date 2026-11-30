<template>
  <div class="flex h-[calc(100vh-5.5rem)] min-h-0 surface-card overflow-hidden">
    <!-- Conversation Sidebar -->
    <aside class="w-64 shrink-0 border-r flex flex-col" style="border-color: var(--border-subtle); background: var(--bg-elevated)">
      <div class="p-3 border-b flex items-center justify-between" style="border-color: var(--border-subtle)">
        <span class="text-xs font-semibold">运维对话历史</span>
        <n-button size="tiny" type="primary" @click="createNew">新建对话</n-button>
      </div>
      <div class="flex-1 overflow-y-auto p-2 space-y-1">
        <div
          v-for="c in conversations"
          :key="c.id"
          @click="selectConv(c.id)"
          class="p-2 rounded text-xs cursor-pointer flex items-center justify-between gap-2"
          :style="activeConvId === c.id ? { background: 'var(--accent-soft)', color: 'var(--accent)' } : { color: 'var(--text-secondary)' }"
        >
          <span class="truncate">{{ c.title }}</span>
          <button @click.stop="deleteConv(c.id)" class="opacity-50 hover:opacity-100">×</button>
        </div>
      </div>
    </aside>

    <!-- Main Chat Area -->
    <div class="flex-1 flex flex-col min-w-0 min-h-0">
      <div class="p-3 border-b flex flex-wrap items-center gap-3" style="border-color: var(--border-subtle)">
        <n-select
          v-model:value="targetServerId"
          clearable
          size="small"
          placeholder="全局多机模式 (可选定目标服务器)"
          style="width: 240px"
          :options="store.servers.map((s) => ({ label: `${s.name} (${s.host})`, value: s.id }))"
        />
        <n-select
          v-model:value="safetyMode"
          size="small"
          style="width: 190px"
          :options="[
            { label: '智能分级 (只读放行)', value: 'smart' },
            { label: '严格步步确认', value: 'strict' },
            { label: '全自动 (+黑名单)', value: 'auto' }
          ]"
        />
        <n-select
          v-model:value="providerId"
          size="small"
          placeholder="默认模型"
          style="width: 210px"
          :options="providers.map((p) => ({ label: `${p.name} (${p.default_model})`, value: p.id }))"
        />
      </div>

      <div ref="chatScroll" class="flex-1 min-h-0 overflow-y-auto p-5 space-y-4 text-sm">
        <div v-if="items.length === 0" class="py-16 text-center space-y-2" style="color: var(--text-muted)">
          <Bot class="w-10 h-10 mx-auto text-sky-400" />
          <div class="text-sm font-medium" style="color: var(--text-primary)">Server Master Linux Ops Agent</div>
          <div class="text-xs">支持跨多台服务器查询实时指标、读取日志、生成并安全执行运维命令。</div>
        </div>

        <div v-for="(item, idx) in items" :key="idx" class="max-w-3xl mx-auto w-full">
          <div v-if="item.kind === 'user'" class="ml-auto max-w-[80%] p-3 rounded-xl text-sm" style="background: var(--accent-soft)">
            {{ item.text }}
          </div>
          <div v-else-if="item.kind === 'assistant'" class="p-3.5 rounded-xl border whitespace-pre-wrap leading-relaxed" style="background: var(--bg-elevated); border-color: var(--border-subtle)">
            {{ item.text }}
          </div>
          <div v-else-if="item.kind === 'tool'" class="p-2.5 rounded-lg border mono text-xs" style="border-color: var(--border-subtle); color: var(--text-secondary)">
            <div class="text-sky-400 font-semibold">⚙ {{ item.tool }} {{ item.args }}</div>
            <pre v-if="item.output" class="mt-1.5 max-h-48 overflow-auto whitespace-pre-wrap">{{ item.output }}</pre>
          </div>
          <div v-else-if="item.kind === 'approval'" class="p-3.5 rounded-xl border space-y-2" style="border-color: var(--warn); background: rgba(245,158,11,0.08)">
            <div class="text-xs font-semibold text-amber-400">⚠ 命令审批确认 · {{ item.approval.risk_reason }}</div>
            <n-input v-model:value="item.editableCommand" type="textarea" :rows="2" class="mono text-xs" :disabled="item.resolved" />
            <div v-if="!item.resolved" class="flex justify-end gap-2">
              <n-button size="small" @click="resolveApproval(item, 'reject')">拒绝</n-button>
              <n-button size="small" type="warning" @click="resolveApproval(item, 'approve')">批准执行</n-button>
            </div>
            <div v-else class="text-xs mono" style="color: var(--text-muted)">已处理: {{ item.resolvedStatus }}</div>
          </div>
          <div v-else-if="item.kind === 'error'" class="p-3 rounded-lg border border-red-500/40 text-red-400 text-xs">
            {{ item.text }}
          </div>
        </div>
      </div>

      <div class="p-4 border-t" style="border-color: var(--border-subtle)">
        <div class="max-w-3xl mx-auto flex gap-2">
          <n-input
            v-model:value="inputText"
            type="textarea"
            :autosize="{ minRows: 1, maxRows: 5 }"
            placeholder="例如：对比所有在线服务器的内存和磁盘负载，找出占用最高的进程..."
            @keydown.enter.exact.prevent="send"
          />
          <n-button type="primary" :loading="streaming" @click="send">发送</n-button>
        </div>
      </div>
    </div>
  </div>
</template>

<script setup lang="ts">
import { nextTick, onMounted, ref } from 'vue'
import { NButton, NInput, NSelect } from 'naive-ui'
import { Bot } from 'lucide-vue-next'
import { apiFetch, postSSE } from '@/api/client'
import { useAppStore } from '@/stores/app'

defineOptions({ name: 'AgentChatView' })

const store = useAppStore()
const conversations = ref<any[]>([])
const providers = ref<any[]>([])
const activeConvId = ref('')
const targetServerId = ref<string | null>(null)
const safetyMode = ref<'smart' | 'strict' | 'auto'>('smart')
const providerId = ref<string | null>(null)
const inputText = ref('')
const streaming = ref(false)
const items = ref<any[]>([])
const chatScroll = ref<HTMLElement>()

function scrollBottom() {
  nextTick(() => {
    if (chatScroll.value) chatScroll.value.scrollTop = chatScroll.value.scrollHeight
  })
}

async function loadConvs() {
  conversations.value = await apiFetch('/api/v1/agent/conversations')
}

async function createNew() {
  const c = await apiFetch('/api/v1/agent/conversations', {
    method: 'POST',
    body: JSON.stringify({
      title: 'New Session',
      server_id: targetServerId.value || '',
      provider_id: providerId.value || '',
      safety_mode: safetyMode.value
    })
  })
  await loadConvs()
  await selectConv(c.id)
}

async function selectConv(id: string) {
  activeConvId.value = id
  const data = await apiFetch<any>(`/api/v1/agent/conversations/${id}`)
  targetServerId.value = data.conversation.server_id || null
  safetyMode.value = data.conversation.safety_mode || 'smart'
  providerId.value = data.conversation.provider_id || providerId.value
  const mapped: any[] = []
  for (const m of data.messages || []) {
    if (m.role === 'user') mapped.push({ kind: 'user', text: m.content })
    else if (m.role === 'assistant' && m.content) mapped.push({ kind: 'assistant', text: m.content })
    else if (m.role === 'tool') mapped.push({ kind: 'tool', callId: m.tool_call_id, tool: 'tool_result', args: '', output: m.content })
  }
  for (const ap of data.pending_approvals || []) {
    mapped.push({ kind: 'approval', approval: ap, editableCommand: ap.command, resolved: false, resolvedStatus: '' })
  }
  items.value = mapped
  scrollBottom()
}

async function deleteConv(id: string) {
  await apiFetch(`/api/v1/agent/conversations/${id}`, { method: 'DELETE' })
  if (activeConvId.value === id) {
    activeConvId.value = ''
    items.value = []
  }
  await loadConvs()
}

function handleSSE(event: string, data: any) {
  if (event === 'delta') {
    const last = items.value[items.value.length - 1]
    if (last && last.kind === 'assistant') last.text += data.text || ''
    else items.value.push({ kind: 'assistant', text: data.text || '' })
  } else if (event === 'tool_call') {
    items.value.push({ kind: 'tool', callId: data.call_id, tool: data.tool, args: data.arguments, output: '' })
  } else if (event === 'tool_result') {
    const t = [...items.value].reverse().find((i) => i.kind === 'tool' && i.callId === data.call_id)
    if (t) t.output = data.output
    else items.value.push({ kind: 'tool', callId: data.call_id, tool: data.tool, args: '', output: data.output })
  } else if (event === 'approval_required') {
    items.value.push({ kind: 'approval', approval: data, editableCommand: data.command, resolved: false, resolvedStatus: '' })
  } else if (event === 'error') {
    items.value.push({ kind: 'error', text: data.message })
  }
  scrollBottom()
}

async function send() {
  const txt = inputText.value.trim()
  if (!txt || streaming.value) return
  if (!activeConvId.value) {
    await createNew()
  }
  inputText.value = ''
  items.value.push({ kind: 'user', text: txt })
  scrollBottom()
  streaming.value = true
  try {
    await postSSE(
      `/api/v1/agent/conversations/${activeConvId.value}/chat`,
      {
        message: txt,
        server_id: targetServerId.value || '',
        provider_id: providerId.value || '',
        safety_mode: safetyMode.value
      },
      { onEvent: handleSSE }
    )
    await loadConvs()
  } catch (e: any) {
    items.value.push({ kind: 'error', text: e.message })
  } finally {
    streaming.value = false
    scrollBottom()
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
      { onEvent: handleSSE }
    )
  } catch (e: any) {
    items.value.push({ kind: 'error', text: e.message })
  } finally {
    streaming.value = false
    scrollBottom()
  }
}

onMounted(async () => {
  providers.value = await apiFetch('/api/v1/llm-providers').catch(() => [])
  const def = providers.value.find((p) => p.is_default) || providers.value[0]
  if (def) providerId.value = def.id
  await loadConvs()
})
</script>
