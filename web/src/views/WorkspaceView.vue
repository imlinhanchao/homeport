<template>
  <div class="flex flex-col h-[calc(100vh-6rem)] min-h-0 surface-card overflow-hidden">
    <!-- Top Tabs & Actions -->
    <div
      class="px-3.5 py-2 border-b flex flex-wrap items-center justify-between gap-2"
      style="border-color: var(--border-subtle); background: var(--bg-elevated)"
    >
      <div class="flex items-center gap-1.5 overflow-x-auto">
        <div
          v-for="tab in tabs"
          :key="tab.key"
          class="flex items-center gap-1 rounded-lg border shrink-0 pr-1"
          :style="
            activeKey === tab.key
              ? { background: 'var(--bg-surface)', borderColor: 'var(--accent)', color: 'var(--text-primary)' }
              : { borderColor: 'transparent', color: 'var(--text-secondary)' }
          "
        >
          <button
            type="button"
            @click="activeKey = tab.key"
            class="flex items-center gap-2 px-3 py-1.5 text-sm cursor-pointer"
          >
            <Terminal class="w-3.5 h-3.5" style="color: var(--accent)" />
            <span class="mono">{{ tab.label }}</span>
          </button>
          <button
            type="button"
            @click.stop="closeTab(tab.key)"
            class="p-1 rounded hover:opacity-100 opacity-65 cursor-pointer"
            aria-label="关闭终端标签页"
          >
            <X class="w-3.5 h-3.5" />
          </button>
        </div>

        <n-dropdown :options="connectMenuOptions" @select="handleConnectSelect">
          <n-button size="small" type="primary" secondary>
            <template #icon><Plus class="w-3.5 h-3.5" /></template>
            打开终端 / 恢复会话
          </n-button>
        </n-dropdown>
      </div>

      <div v-if="activeTab" class="flex items-center gap-2">
        <n-button size="small" :type="showSftp ? 'primary' : 'default'" @click="showSftp = !showSftp">
          <template #icon><FolderOpen class="w-3.5 h-3.5" /></template>
          SFTP 文件
        </n-button>
        <n-button size="small" :type="showAgent ? 'primary' : 'default'" @click="showAgent = !showAgent">
          <template #icon><Bot class="w-3.5 h-3.5" /></template>
          AI 伴随助手
        </n-button>
      </div>
    </div>

    <!-- Workspace Split Area -->
    <div v-if="activeTab" class="flex-1 min-h-0 flex overflow-hidden">
      <!-- Left/Main Terminal + Optional SFTP Split -->
      <div class="flex-1 min-w-0 flex flex-col min-h-0">
        <div class="flex-1 min-h-0 relative">
          <TerminalPane
            v-for="tab in tabs"
            v-show="tab.key === activeKey"
            :key="tab.key"
            :ref="(el) => setTermRef(tab.key, el)"
            :server-id="tab.serverId"
            :initial-session-id="tab.sessionId"
            @session-ready="(sid) => (tab.sessionId = sid)"
          />
        </div>
        <div v-if="showSftp" class="h-72 border-t min-h-0" style="border-color: var(--border-subtle)">
          <SftpManager :server-id="activeTab.serverId" />
        </div>
      </div>

      <!-- Right Companion Agent Drawer -->
      <div v-if="showAgent" class="w-96 shrink-0 border-l min-h-0 hidden md:block" style="border-color: var(--border-subtle)">
        <AgentDrawer
          :server-id="activeTab.serverId"
          :terminal-session-id="activeTab.sessionId"
          @insert-command="insertToActiveTerminal"
        />
      </div>
    </div>

    <!-- Empty State -->
    <div v-else class="flex-1 flex flex-col items-center justify-center p-8 space-y-5 text-center">
      <div class="w-14 h-14 rounded-2xl flex items-center justify-center" style="background: var(--accent-soft); color: var(--accent)">
        <Terminal class="w-7 h-7" />
      </div>
      <div class="space-y-1.5 max-w-lg">
        <div class="text-base font-semibold">持久化 SSH 终端工作台</div>
        <div class="text-sm" style="color: var(--text-secondary)">
          选择一台纳管服务器开启交互式 SSH Shell、可视化 SFTP 文件管理与终端上下文 AI 助手；切换页面时当前终端会话将保持连接。
        </div>
      </div>
      <div v-if="store.servers.length > 0" class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-2.5 max-w-2xl w-full">
        <button
          v-for="s in store.servers"
          :key="s.id"
          type="button"
          @click="openNewTab(s.id)"
          class="surface-elevated p-3 text-left flex items-center justify-between gap-2 hover:border-sky-500/50 cursor-pointer"
        >
          <div class="min-w-0">
            <div class="text-sm font-semibold truncate">{{ s.name }}</div>
            <div class="text-xs mono truncate" style="color: var(--text-muted)">{{ s.host }}:{{ s.port }}</div>
          </div>
          <Terminal class="w-4 h-4 shrink-0" style="color: var(--accent)" />
        </button>
      </div>
      <n-button v-else type="primary" size="small" @click="router.push('/servers')">先去添加服务器</n-button>
    </div>
  </div>
</template>

<script setup lang="ts">
import { computed, onActivated, onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { NButton, NDropdown } from 'naive-ui'
import { Bot, FolderOpen, Plus, Terminal, X } from 'lucide-vue-next'
import { apiFetch } from '@/api/client'
import { useAppStore } from '@/stores/app'
import TerminalPane from '@/components/TerminalPane.vue'
import SftpManager from '@/components/SftpManager.vue'
import AgentDrawer from '@/components/AgentDrawer.vue'

defineOptions({ name: 'WorkspaceView' })

interface TermTab {
  key: string
  serverId: string
  label: string
  sessionId?: string
}

const route = useRoute()
const router = useRouter()
const store = useAppStore()
const tabs = ref<TermTab[]>([])
const activeKey = ref('')
const showSftp = ref(false)
const showAgent = ref(false)
const detachedSessions = ref<Array<{ session_id: string; server_id: string; server_name: string }>>([])
const termRefs = new Map<string, any>()

function setTermRef(key: string, el: any) {
  if (el) termRefs.set(key, el)
  else termRefs.delete(key)
}

const activeTab = computed(() => tabs.value.find((t) => t.key === activeKey.value) || null)

const connectMenuOptions = computed(() => {
  const srvOpts = store.servers.map((s) => ({
    label: `新建连接: ${s.name} (${s.host})`,
    key: `new:${s.id}`
  }))
  const resOpts = detachedSessions.value.map((d) => ({
    label: `恢复驻留会话: ${d.server_name} [${d.session_id.slice(0, 8)}]`,
    key: `resume:${d.server_id}:${d.session_id}`
  }))
  return resOpts.length ? [...srvOpts, { type: 'divider', key: 'div' }, ...resOpts] : srvOpts
})

function openNewTab(serverId: string, resumeSessionId?: string) {
  const srv = store.servers.find((s) => s.id === serverId)
  const key = `${serverId}-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`
  tabs.value.push({
    key,
    serverId,
    label: srv ? srv.name : serverId,
    sessionId: resumeSessionId
  })
  activeKey.value = key
}

function handleConnectSelect(key: string) {
  if (key.startsWith('new:')) {
    openNewTab(key.slice(4))
  } else if (key.startsWith('resume:')) {
    const [, sid, sessId] = key.split(':')
    openNewTab(sid, sessId)
  }
}

function closeTab(key: string) {
  const idx = tabs.value.findIndex((t) => t.key === key)
  if (idx >= 0) {
    tabs.value.splice(idx, 1)
    if (activeKey.value === key) {
      activeKey.value = tabs.value[tabs.value.length - 1]?.key || ''
    }
  }
}

function insertToActiveTerminal(cmd: string) {
  if (!activeTab.value) return
  const comp = termRefs.get(activeTab.value.key)
  comp?.sendCommand(cmd)
}

function consumeRouteQuery() {
  if (route.path !== '/workspace') return
  const qSrv = route.query.server as string | undefined
  const qAgent = route.query.agent as string | undefined
  const qSftp = route.query.sftp as string | undefined
  if (!qSrv && !qAgent && !qSftp) return
  if (qSrv) {
    const existing = tabs.value.find((t) => t.serverId === qSrv)
    if (existing) {
      activeKey.value = existing.key
    } else {
      openNewTab(qSrv)
    }
  }
  if (qAgent === '1') showAgent.value = true
  if (qSftp === '1') showSftp.value = true
  router.replace({ path: '/workspace' })
}

async function refreshDetachedSessions() {
  detachedSessions.value = await apiFetch('/api/v1/terminal/sessions').catch(() => [])
}

onMounted(async () => {
  await refreshDetachedSessions()
  consumeRouteQuery()
})

onActivated(async () => {
  await refreshDetachedSessions()
  consumeRouteQuery()
})

watch(() => route.query, () => consumeRouteQuery())
</script>
