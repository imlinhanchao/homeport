<template>
  <div class="flex h-[calc(100dvh-4.75rem)] sm:h-[calc(100dvh-5.5rem)] lg:h-[calc(100dvh-6.5rem)] min-h-0 surface-card overflow-hidden">
    <!-- Desktop Conversation Sidebar -->
    <aside
      class="hidden lg:flex w-64 shrink-0 border-r flex-col"
      style="border-color: var(--border-subtle); background: var(--bg-elevated)"
    >
      <div class="p-3.5 border-b flex items-center justify-between" style="border-color: var(--border-subtle)">
        <span class="text-sm font-semibold">运维对话历史</span>
        <n-button size="small" type="primary" @click="createNew">
          <template #icon><Plus class="w-3.5 h-3.5" /></template>
          新对话
        </n-button>
      </div>
      <div class="flex-1 overflow-y-auto p-2.5 space-y-1">
        <div
          v-for="c in conversations"
          :key="c.id"
          class="rounded-lg flex items-center justify-between gap-1 border"
          :style="
            activeConvId === c.id
              ? { background: 'var(--accent-soft)', borderColor: 'var(--accent-border)', color: 'var(--accent)' }
              : { borderColor: 'transparent', color: 'var(--text-secondary)' }
          "
        >
          <button type="button" @click="selectConv(c.id)" class="flex-1 min-w-0 px-2.5 py-2 text-sm text-left truncate cursor-pointer">
            {{ c.title }}
          </button>
          <button
            type="button"
            @click.stop="deleteConv(c.id)"
            class="p-1.5 mr-1 opacity-60 hover:opacity-100 cursor-pointer"
            aria-label="删除对话"
          >
            <X class="w-3.5 h-3.5" />
          </button>
        </div>
      </div>
    </aside>

    <!-- Mobile Conversation History Drawer -->
    <n-drawer v-model:show="showHistoryDrawer" placement="left" :width="280">
      <n-drawer-content title="运维对话历史" closable>
        <div class="space-y-3">
          <n-button type="primary" block size="small" @click="createNew">
            <template #icon><Plus class="w-3.5 h-3.5" /></template>
            新建对话
          </n-button>
          <div class="space-y-1">
            <div
              v-for="c in conversations"
              :key="c.id"
              class="rounded-lg flex items-center justify-between gap-1 border"
              :style="
                activeConvId === c.id
                  ? { background: 'var(--accent-soft)', borderColor: 'var(--accent-border)', color: 'var(--accent)' }
                  : { borderColor: 'transparent', color: 'var(--text-secondary)' }
              "
            >
              <button
                type="button"
                @click="selectConv(c.id)"
                class="flex-1 min-w-0 px-2.5 py-2 text-sm text-left truncate cursor-pointer"
              >
                {{ c.title }}
              </button>
              <button
                type="button"
                @click.stop="deleteConv(c.id)"
                class="p-1.5 mr-1 opacity-60 hover:opacity-100 cursor-pointer"
                aria-label="删除对话"
              >
                <X class="w-3.5 h-3.5" />
              </button>
            </div>
          </div>
        </div>
      </n-drawer-content>
    </n-drawer>

    <!-- Main Chat Area -->
    <div class="flex-1 flex flex-col min-w-0 min-h-0">
      <!-- Clean Top Header -->
      <div class="px-3.5 py-2.5 border-b flex items-center justify-between gap-2" style="border-color: var(--border-subtle)">
        <div class="flex items-center gap-2 min-w-0">
          <n-button class="lg:hidden shrink-0" size="small" quaternary @click="showHistoryDrawer = true" aria-label="打开对话历史">
            <template #icon><History class="w-4 h-4" /></template>
          </n-button>
          <Sparkles class="w-4 h-4 shrink-0" style="color: var(--brand)" />
          <span class="text-sm font-semibold truncate">AI 运维助手</span>
        </div>
        <n-button size="small" quaternary @click="createNew" title="新建对话">
          <template #icon><Plus class="w-4 h-4" /></template>
          <span class="hidden sm:inline">新对话</span>
        </n-button>
      </div>

      <div ref="chatScroll" class="flex-1 min-h-0 overflow-y-auto p-4 sm:p-6 space-y-5 text-sm">
        <div v-if="items.length === 0" class="py-10 text-center space-y-4 max-w-xl mx-auto">
          <div class="w-12 h-12 rounded-2xl mx-auto flex items-center justify-center" style="background: var(--brand-soft); color: var(--brand)">
            <Sparkles class="w-6 h-6" />
          </div>
          <div>
            <div class="text-base font-bold">Homeport AI Ops Agent</div>
            <div class="text-sm mt-1" style="color: var(--text-secondary)">
              跨 Linux / macOS / Windows 主机查询实时指标、定位日志并安全执行运维命令。
            </div>
          </div>
          <div class="space-y-2 text-left pt-2">
            <button
              v-for="q in starterPrompts"
              :key="q"
              type="button"
              @click="sendQuick(q)"
              class="w-full px-4 py-3 rounded-xl flex items-center justify-between gap-3 text-sm cursor-pointer hover:opacity-90"
              style="background: var(--bg-elevated); color: var(--text-primary)"
            >
              <span>{{ q }}</span>
              <ArrowUpRight class="w-4 h-4 shrink-0" style="color: var(--brand)" />
            </button>
          </div>
        </div>

        <div v-for="(item, idx) in items" :key="idx" class="max-w-3xl mx-auto w-full">
          <div
            v-if="item.kind === 'user'"
            class="ml-auto max-w-[82%] px-4 py-2.5 rounded-2xl text-sm"
            style="background: var(--brand-soft); color: var(--text-primary)"
          >
            {{ item.text }}
          </div>
          <div v-else-if="item.kind === 'assistant'" class="space-y-1.5">
            <div class="flex items-center gap-1.5 text-xs font-semibold" style="color: var(--text-muted)">
              <Sparkles class="w-3.5 h-3.5" style="color: var(--brand)" />
              <span>Homeport AI</span>
            </div>
            <MarkdownRenderer
              :content="item.text"
              :show-insert="Boolean(targetServerId)"
              insert-label="打开终端"
              @insert-code="(code) => openTargetTerminal(code)"
            />
          </div>
          <details
            v-else-if="item.kind === 'tool'"
            class="p-3 rounded-lg border mono text-xs"
            style="border-color: var(--border-subtle); background: var(--bg-elevated); color: var(--text-secondary)"
          >
            <summary class="flex items-center gap-2 font-semibold cursor-pointer" style="color: var(--accent)">
              <Wrench class="w-3.5 h-3.5 shrink-0" />
              <span class="truncate">{{ item.tool }} {{ item.args }}</span>
            </summary>
            <pre v-if="item.output" class="mt-2 max-h-52 overflow-auto whitespace-pre-wrap">{{ item.output }}</pre>
          </details>
          <div
            v-else-if="item.kind === 'approval'"
            class="p-4 rounded-xl border space-y-2.5"
            style="border-color: var(--warn); background: var(--warn-soft)"
          >
            <div class="flex items-center gap-2 text-sm font-semibold" style="color: var(--warn)">
              <TriangleAlert class="w-4 h-4 shrink-0" />
              <span>命令审批确认 · {{ item.approval.risk_reason }}</span>
            </div>
            <n-input v-model:value="item.editableCommand" type="textarea" :rows="2" class="mono text-sm" :disabled="item.resolved" />
            <div v-if="!item.resolved" class="flex justify-end gap-2">
              <n-button size="small" @click="resolveApproval(item, 'reject')">拒绝</n-button>
              <n-button size="small" type="warning" @click="resolveApproval(item, 'approve')">批准执行</n-button>
            </div>
            <div v-else class="text-xs mono" style="color: var(--text-muted)">已处理: {{ item.resolvedStatus }}</div>
          </div>
          <div
            v-else-if="item.kind === 'error'"
            class="p-3 rounded-lg border text-sm"
            style="border-color: var(--crit); background: var(--crit-soft); color: var(--crit)"
          >
            {{ item.text }}
          </div>
        </div>
      </div>

      <!-- Bottom Context Strip + Input Bar -->
      <div class="p-3 sm:p-4 border-t space-y-2.5" style="border-color: var(--border-subtle)">
        <div class="max-w-3xl mx-auto flex items-center gap-2 overflow-x-auto no-scrollbar">
          <n-select
            v-model:value="targetServerId"
            clearable
            size="small"
            placeholder="主机: 全局多机"
            class="shrink-0"
            style="width: 170px"
            :options="store.servers.map((s) => ({ label: s.name, value: s.id }))"
          />
          <n-select
            v-model:value="safetyMode"
            size="small"
            class="shrink-0"
            style="width: 145px"
            :options="[
              { label: '策略: 智能分级', value: 'smart' },
              { label: '策略: 严格确认', value: 'strict' },
              { label: '策略: 全自动', value: 'auto' }
            ]"
          />
          <n-select
            v-if="providers.length > 0"
            v-model:value="providerId"
            size="small"
            placeholder="默认模型"
            class="shrink-0"
            style="width: 170px"
            :options="providers.map((p) => ({ label: p.name, value: p.id }))"
          />
        </div>
        <div class="max-w-3xl mx-auto flex items-end gap-2">
          <n-input
            v-model:value="inputText"
            type="textarea"
            :autosize="{ minRows: 1, maxRows: 5 }"
            placeholder="输入全集群或单机运维指令..."
            @keydown.enter.exact.prevent="send"
          />
          <n-button type="primary" circle :loading="streaming" @click="send" aria-label="发送">
            <template #icon><Send class="w-4 h-4" /></template>
          </n-button>
        </div>
      </div>
    </div>
  </div>
</template>

<script setup lang="ts">
import { nextTick, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { NButton, NDrawer, NDrawerContent, NInput, NSelect, useMessage } from 'naive-ui'
import { ArrowUpRight, History, Plus, Send, Sparkles, TriangleAlert, Wrench, X } from 'lucide-vue-next'
import { apiFetch, postSSE } from '@/api/client'
import { useAppStore } from '@/stores/app'
import MarkdownRenderer from '@/components/MarkdownRenderer.vue'

defineOptions({ name: 'AgentChatView' })

const starterPrompts = [
  '汇总所有在线服务器的 CPU、内存与磁盘使用率并标注风险主机',
  '分析当前集群中触发的告警事件并给出排查步骤',
  '检查目标主机端口监听状态与高负载进程'
]

const store = useAppStore()
const router = useRouter()
const message = useMessage()

function openTargetTerminal(code: string) {
  if (!targetServerId.value) return
  navigator.clipboard?.writeText(code).catch(() => {})
  message.success('已复制命令并前往主机终端')
  router.push({ path: '/workspace', query: { server: targetServerId.value } })
}
const conversations = ref<any[]>([])
const providers = ref<any[]>([])
const activeConvId = ref('')
const showHistoryDrawer = ref(false)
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
  showHistoryDrawer.value = false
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

function sendQuick(text: string) {
  inputText.value = text
  send()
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
