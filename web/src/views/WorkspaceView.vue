<template>
  <div class="flex flex-col h-[calc(100dvh-4.75rem)] sm:h-[calc(100dvh-5.5rem)] lg:h-[calc(100dvh-6.5rem)] min-h-0 surface-card overflow-hidden">
    <!-- Top Tabs & Actions -->
    <div
      class="px-2.5 sm:px-3.5 py-2 border-b flex flex-wrap items-center justify-between gap-2"
      style="border-color: var(--border-subtle); background: var(--bg-elevated)"
    >
      <div class="flex items-center gap-1.5 overflow-x-auto no-scrollbar min-w-0 flex-1">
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
            class="flex items-center gap-1.5 sm:gap-2 px-2.5 sm:px-3 py-1.5 text-xs sm:text-sm cursor-pointer"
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
          <n-button size="small" type="primary" secondary class="shrink-0">
            <template #icon><Plus class="w-3.5 h-3.5" /></template>
            <span class="hidden sm:inline">打开终端 / 恢复会话</span>
            <span class="sm:hidden">新建终端</span>
          </n-button>
        </n-dropdown>
      </div>

      <div v-if="activeTab" class="hidden sm:flex items-center gap-2 shrink-0">
        <n-button size="small" :type="showSftp ? 'primary' : 'default'" @click="showSftp = !showSftp">
          <template #icon><FolderOpen class="w-3.5 h-3.5" /></template>
          <span class="hidden sm:inline">SFTP 文件</span>
          <span class="sm:hidden">SFTP</span>
        </n-button>
        <n-button size="small" :type="showAgent ? 'primary' : 'default'" @click="showAgent = !showAgent">
          <template #icon><Bot class="w-3.5 h-3.5" /></template>
          <span class="hidden sm:inline">AI 伴随助手</span>
          <span class="sm:hidden">AI 助手</span>
        </n-button>
      </div>
    </div>

    <!-- Workspace Split Area -->
    <div v-if="activeTab" class="flex-1 min-h-0 flex overflow-hidden">
      <!-- Left/Main Terminal + Optional Desktop SFTP Split -->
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
            @escalate-to-agent="handleEscalateToAgent"
          >
            <template #mobile-actions>
              <div class="sm:hidden flex items-center gap-1.5">
                <n-button
                  size="tiny"
                  :type="showSftp ? 'primary' : 'default'"
                  :secondary="!showSftp"
                  title="SFTP 文件"
                  aria-label="SFTP 文件"
                  @click="showSftp = !showSftp"
                >
                  <template #icon><FolderOpen class="w-3.5 h-3.5" /></template>
                </n-button>
                <n-button
                  size="tiny"
                  :type="showAgent ? 'primary' : 'default'"
                  :secondary="!showAgent"
                  title="AI 伴随助手"
                  aria-label="AI 伴随助手"
                  @click="showAgent = !showAgent"
                >
                  <template #icon><Bot class="w-3.5 h-3.5" /></template>
                </n-button>
              </div>
            </template>
          </TerminalPane>
        </div>
        <template v-if="showSftp && !isCompactViewport">
          <div
            @mousedown="startResizeSftp"
            class="h-1.5 shrink-0 border-t cursor-row-resize hover:bg-sky-500/20 transition-colors"
            style="border-color: var(--border-subtle); background: var(--bg-elevated)"
            title="上下拖拽调整 SFTP 面板高度"
          />
          <div class="min-h-0 shrink-0" :style="{ height: `${sftpHeight}px` }">
            <SftpManager :server-id="activeTab.serverId" closable @close="showSftp = false" />
          </div>
        </template>
      </div>

      <!-- Desktop Right Companion Agent Drawer -->
      <div
        v-if="showAgent && !isCompactViewport"
        class="w-[350px] xl:w-96 shrink-0 border-l min-h-0"
        style="border-color: var(--border-subtle)"
      >
        <AgentDrawer
          ref="desktopAgentRef"
          :server-id="activeTab.serverId"
          :terminal-session-id="activeTab.sessionId"
          closable
          @close="showAgent = false"
          @insert-command="insertToActiveTerminal"
        />
      </div>
    </div>

    <!-- Mobile / Tablet SFTP Bottom Drawer -->
    <n-drawer v-if="activeTab && isCompactViewport" v-model:show="showSftp" placement="bottom" height="80dvh">
      <n-drawer-content :body-content-style="{ padding: '0', height: '100%' }">
        <SftpManager :server-id="activeTab.serverId" closable @close="showSftp = false" />
      </n-drawer-content>
    </n-drawer>

    <!-- Mobile / Tablet Companion Agent Bottom Drawer -->
    <n-drawer v-if="activeTab && isCompactViewport" v-model:show="showAgent" placement="bottom" height="82dvh">
      <n-drawer-content :body-content-style="{ padding: '0', height: '100%' }">
        <AgentDrawer
          ref="mobileAgentRef"
          :server-id="activeTab.serverId"
          :terminal-session-id="activeTab.sessionId"
          closable
          @close="showAgent = false"
          @insert-command="onCompactInsertCommand"
        />
      </n-drawer-content>
    </n-drawer>

    <!-- Empty State -->
    <div v-if="!activeTab" class="flex-1 min-h-0 overflow-y-auto p-5 sm:p-8">
      <div class="min-h-full flex flex-col items-center justify-center space-y-5 text-center">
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
              <div class="text-xs mono truncate" style="color: var(--text-muted)">{{ formatServerEndpoint(s) }}</div>
            </div>
            <Terminal class="w-4 h-4 shrink-0" style="color: var(--accent)" />
          </button>
        </div>
        <n-button v-else type="primary" size="small" @click="router.push('/servers')">先去添加服务器</n-button>
      </div>
    </div>
  </div>
</template>

<script setup lang="ts">
import { computed, nextTick, onActivated, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { NButton, NDrawer, NDrawerContent, NDropdown } from 'naive-ui'
import { Bot, FolderOpen, Plus, Terminal, X } from 'lucide-vue-next'
import { apiFetch } from '@/api/client'
import { formatServerEndpoint, useAppStore } from '@/stores/app'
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
const sftpHeight = ref(210)
const isCompactViewport = ref(typeof window !== 'undefined' ? window.innerWidth < 1024 : false)
let compactMQ: MediaQueryList | null = null
const updateCompactViewport = () => {
  if (compactMQ) isCompactViewport.value = compactMQ.matches
}
const detachedSessions = ref<Array<{ session_id: string; server_id: string; server_name: string }>>([])
const termRefs = new Map<string, any>()
const desktopAgentRef = ref<InstanceType<typeof AgentDrawer> | null>(null)
const mobileAgentRef = ref<InstanceType<typeof AgentDrawer> | null>(null)

function setTermRef(key: string, el: any) {
  if (el) termRefs.set(key, el)
  else termRefs.delete(key)
}

const activeTab = computed(() => tabs.value.find((t) => t.key === activeKey.value) || null)

const connectMenuOptions = computed(() => {
  const srvOpts = store.servers.map((s) => ({
    label: `新建连接: ${s.name} (${s.is_local ? '本机直管' : s.host})`,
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
  if (!cmd.trim().includes('\n') && comp?.fillCommand) {
    comp.fillCommand(cmd)
  } else {
    comp?.sendCommand(cmd)
  }
}

async function handleEscalateToAgent(prompt: string) {
  showAgent.value = true
  await nextTick()
  const drawer = isCompactViewport.value ? mobileAgentRef.value : desktopAgentRef.value
  drawer?.sendQuick(prompt)
}

function onCompactInsertCommand(cmd: string) {
  insertToActiveTerminal(cmd)
  showAgent.value = false
}

function startResizeSftp(ev: MouseEvent) {
  ev.preventDefault()
  const startY = ev.clientY
  const startH = sftpHeight.value
  const onMove = (m: MouseEvent) => {
    const next = startH + (startY - m.clientY)
    sftpHeight.value = Math.min(460, Math.max(150, next))
  }
  const onUp = () => {
    window.removeEventListener('mousemove', onMove)
    window.removeEventListener('mouseup', onUp)
  }
  window.addEventListener('mousemove', onMove)
  window.addEventListener('mouseup', onUp)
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
  if (typeof window !== 'undefined') {
    compactMQ = window.matchMedia('(max-width: 1023px)')
    isCompactViewport.value = compactMQ.matches
    compactMQ.addEventListener('change', updateCompactViewport)
  }
  await refreshDetachedSessions()
  consumeRouteQuery()
})

onBeforeUnmount(() => {
  compactMQ?.removeEventListener('change', updateCompactViewport)
})

onActivated(async () => {
  await refreshDetachedSessions()
  consumeRouteQuery()
})

watch(() => route.query, () => consumeRouteQuery())
</script>
