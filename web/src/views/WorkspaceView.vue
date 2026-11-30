<template>
  <div class="flex flex-col h-[calc(100vh-5.5rem)] min-h-0 surface-card overflow-hidden">
    <!-- Top Tabs & Actions -->
    <div class="px-3 py-2 border-b flex flex-wrap items-center justify-between gap-2" style="border-color: var(--border-subtle); background: var(--bg-elevated)">
      <div class="flex items-center gap-1.5 overflow-x-auto">
        <div
          v-for="tab in tabs"
          :key="tab.key"
          @click="activeKey = tab.key"
          class="flex items-center gap-2 px-3 py-1.5 rounded text-xs cursor-pointer border shrink-0"
          :style="
            activeKey === tab.key
              ? { background: 'var(--bg-surface)', borderColor: 'var(--accent)', color: 'var(--text-primary)' }
              : { borderColor: 'transparent', color: 'var(--text-secondary)' }
          "
        >
          <Terminal class="w-3.5 h-3.5 text-sky-400" />
          <span class="mono">{{ tab.label }}</span>
          <button @click.stop="closeTab(tab.key)" class="opacity-60 hover:opacity-100 ml-1">×</button>
        </div>

        <n-dropdown :options="connectMenuOptions" @select="handleConnectSelect">
          <n-button size="tiny" type="primary" secondary>+ 打开终端 / 恢复会话</n-button>
        </n-dropdown>
      </div>

      <div v-if="activeTab" class="flex items-center gap-2">
        <n-button size="tiny" :type="showSftp ? 'primary' : 'default'" @click="showSftp = !showSftp">
          <template #icon><FolderOpen class="w-3.5 h-3.5" /></template>
          SFTP 文件
        </n-button>
        <n-button size="tiny" :type="showAgent ? 'primary' : 'default'" @click="showAgent = !showAgent">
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
      <div v-if="showAgent" class="w-96 shrink-0 border-l min-h-0" style="border-color: var(--border-subtle)">
        <AgentDrawer
          :server-id="activeTab.serverId"
          :terminal-session-id="activeTab.sessionId"
          @insert-command="insertToActiveTerminal"
        />
      </div>
    </div>

    <!-- Empty State -->
    <div v-else class="flex-1 flex flex-col items-center justify-center p-8 space-y-4">
      <Terminal class="w-12 h-12" style="color: var(--text-muted)" />
      <div class="text-sm" style="color: var(--text-secondary)">选择一台纳管服务器开启交互式 SSH Shell、SFTP 文件管理与伴随式 AI Agent。</div>
      <div class="flex flex-wrap gap-2 justify-center">
        <n-button v-for="s in store.servers" :key="s.id" size="small" type="primary" secondary @click="openNewTab(s.id)">
          连接 {{ s.name }} ({{ s.host }})
        </n-button>
      </div>
    </div>
  </div>
</template>

<script setup lang="ts">
import { computed, onActivated, onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { NButton, NDropdown } from 'naive-ui'
import { Bot, FolderOpen, Terminal } from 'lucide-vue-next'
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
  if (!qSrv && !qAgent) return
  if (qSrv) {
    const existing = tabs.value.find((t) => t.serverId === qSrv)
    if (existing) {
      activeKey.value = existing.key
    } else {
      openNewTab(qSrv)
    }
  }
  if (qAgent === '1') {
    showAgent.value = true
  }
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
