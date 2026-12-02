<template>
  <div class="flex h-dvh overflow-hidden" style="background: var(--bg-canvas); color: var(--text-primary)">
    <!-- Desktop Left Navigation Rail -->
    <aside
      class="hidden lg:flex flex-col shrink-0 border-r transition-all duration-150"
      :class="collapsed ? 'w-[72px]' : 'w-60'"
      style="background: var(--bg-surface); border-color: var(--border-subtle)"
    >
      <div class="h-14 flex items-center gap-3 px-4 border-b" style="border-color: var(--border-subtle)">
        <div
          class="w-8 h-8 rounded-xl flex items-center justify-center p-1.5 shrink-0"
          style="background: #0A1B2A"
        >
          <img src="/homeport-mark-dark.svg" alt="Homeport" class="w-full h-full object-contain" />
        </div>
        <div v-if="!collapsed" class="min-w-0">
          <div class="text-sm font-bold tracking-tight truncate">Homeport</div>
          <div class="text-xs truncate flex items-center gap-1.5" style="color: var(--text-muted)">
            <span
              class="w-1.5 h-1.5 rounded-full shrink-0"
              :style="{ background: store.wsConnected ? 'var(--ok)' : 'var(--warn)' }"
            />
            <span>{{ store.wsConnected ? '实时同步' : '重连中...' }}</span>
          </div>
        </div>
      </div>

      <nav class="flex-1 py-4 px-2.5 space-y-5 overflow-y-auto" aria-label="主导航">
        <div v-for="group in navGroups" :key="group.title" class="space-y-1">
          <div
            v-if="!collapsed"
            class="px-3 pb-1 text-[11px] font-semibold tracking-wider uppercase"
            style="color: var(--text-muted)"
          >
            {{ group.title }}
          </div>
          <button
            v-for="item in group.items"
            :key="item.path"
            type="button"
            @click="navigateTo(item.path)"
            :aria-current="isActive(item.path) ? 'page' : undefined"
            class="w-full flex items-center gap-2.5 px-3 py-2 rounded-xl text-sm cursor-pointer"
            :style="
              isActive(item.path)
                ? {
                    background: 'var(--brand-soft)',
                    color: 'var(--brand)',
                    fontWeight: 600
                  }
                : { color: 'var(--text-secondary)' }
            "
          >
            <component :is="item.icon" class="w-4 h-4 shrink-0" />
            <span v-if="!collapsed" class="truncate">{{ item.label }}</span>
            <span
              v-if="!collapsed && item.badge && item.badge > 0"
              class="ml-auto ops-badge ops-badge-crit mono"
            >
              {{ item.badge }}
            </span>
          </button>
        </div>
      </nav>

      <div class="p-2.5 border-t flex items-center justify-between" style="border-color: var(--border-subtle)">
        <button
          type="button"
          @click="collapsed = !collapsed"
          class="p-2 rounded-xl hover:opacity-80 cursor-pointer"
          style="color: var(--text-secondary)"
          :aria-label="collapsed ? '展开侧边导航' : '收起侧边导航'"
          :title="collapsed ? '展开导航' : '收起导航'"
        >
          <PanelLeftOpen v-if="collapsed" class="w-4 h-4" />
          <PanelLeftClose v-else class="w-4 h-4" />
        </button>
        <div v-if="!collapsed" class="pr-2 text-xs truncate" style="color: var(--text-muted)">
          {{ store.user?.username }} · {{ store.user?.role }}
        </div>
      </div>
    </aside>

    <!-- Main Column -->
    <div class="flex-1 flex flex-col min-w-0 overflow-hidden">
      <!-- Mobile Reconnect Strip -->
      <div
        v-if="!store.wsConnected"
        class="lg:hidden px-4 py-1.5 text-xs font-semibold flex items-center justify-center gap-2 shrink-0"
        style="background: var(--warn-soft); color: var(--warn)"
      >
        <span class="w-1.5 h-1.5 rounded-full" style="background: var(--warn)" />
        实时通道重连中，正在自动恢复...
      </div>

      <!-- Top Header -->
      <header
        class="h-14 shrink-0 px-4 lg:px-6 flex items-center justify-between gap-3"
        style="background: var(--bg-canvas)"
      >
        <div class="flex items-center gap-2.5 min-w-0">
          <h1 class="text-lg font-bold tracking-tight truncate">{{ currentMeta.label }}</h1>
          <span
            class="lg:hidden w-2 h-2 rounded-full shrink-0"
            :style="{ background: store.wsConnected ? 'var(--ok)' : 'var(--warn)' }"
            :title="store.wsConnected ? '实时同步中' : '重连中'"
          />
        </div>

        <div class="flex items-center gap-2 shrink-0">
          <n-select
            v-if="store.servers.length > 0"
            v-model:value="quickServerId"
            filterable
            clearable
            size="small"
            placeholder="快速跳转主机..."
            class="hidden md:block"
            style="width: 210px"
            :options="store.servers.map((s) => ({ label: `${s.name} (${s.host})`, value: s.id }))"
            @update:value="handleQuickServer"
          />

          <n-button
            quaternary
            size="small"
            class="hidden sm:inline-flex"
            @click="requestBrowserNotify"
            title="开启浏览器告警桌面通知"
            aria-label="开启浏览器通知"
          >
            <template #icon><BellRing class="w-4 h-4" /></template>
          </n-button>

          <n-popover trigger="click" placement="bottom-end" :style="{ width: 'min(350px, calc(100vw - 24px))' }">
            <template #trigger>
              <n-badge :value="store.unreadAlertCount" :max="99">
                <n-button quaternary size="small" aria-label="查看活跃告警">
                  <template #icon><Bell class="w-4 h-4" /></template>
                </n-button>
              </n-badge>
            </template>
            <div class="space-y-3">
              <div class="flex items-center justify-between">
                <span class="text-sm font-semibold">实时告警 ({{ store.activeAlerts.length }})</span>
                <n-button text size="small" type="primary" @click="router.push('/alerts')">进入告警中心</n-button>
              </div>
              <div v-if="store.activeAlerts.length === 0" class="text-sm py-4 text-center" style="color: var(--text-muted)">
                当前无活跃告警
              </div>
              <div v-else class="max-h-72 overflow-y-auto space-y-2">
                <div
                  v-for="a in store.activeAlerts.slice(0, 6)"
                  :key="a.id"
                  class="p-2.5 rounded-xl text-sm"
                  style="background: var(--bg-elevated)"
                >
                  <div class="flex items-center justify-between gap-2 font-medium">
                    <span class="truncate" style="color: var(--crit)">{{ a.server_name }} · {{ a.rule_name }}</span>
                    <span class="ops-badge ops-badge-crit mono">{{ a.severity }}</span>
                  </div>
                  <div class="mt-1 text-xs" style="color: var(--text-secondary)">{{ a.message }}</div>
                </div>
              </div>
            </div>
          </n-popover>

          <n-button
            quaternary
            size="small"
            @click="store.toggleTheme()"
            :title="store.darkMode ? '切换亮色主题' : '切换暗色主题'"
            aria-label="切换主题"
          >
            <template #icon>
              <Sun v-if="store.darkMode" class="w-4 h-4" />
              <Moon v-else class="w-4 h-4" />
            </template>
          </n-button>

          <n-dropdown :options="userMenuOptions" @select="handleUserAction">
            <button
              type="button"
              class="w-8 h-8 rounded-full flex items-center justify-center text-xs font-bold cursor-pointer border"
              style="background: var(--brand-soft); color: var(--brand); border-color: var(--accent-border)"
              :title="`${store.user?.username || ''} (${store.user?.role || ''})`"
              aria-label="用户与系统设置"
            >
              {{ avatarLetter }}
            </button>
          </n-dropdown>
        </div>
      </header>

      <!-- Main Viewport -->
      <main class="flex-1 overflow-auto px-3 pb-3 sm:px-4 sm:pb-4 lg:px-6 lg:pb-6">
        <slot />
      </main>

      <!-- Mobile 4-Tab Bottom Navigation Bar -->
      <nav
        class="lg:hidden shrink-0 h-16 px-2 border-t grid grid-cols-4 items-center"
        style="background: var(--bg-surface); border-color: var(--border-subtle)"
        aria-label="移动端底部导航"
      >
        <button
          v-for="tab in mobileTabs"
          :key="tab.path"
          type="button"
          @click="navigateTo(tab.path)"
          class="flex flex-col items-center justify-center gap-1 py-1 rounded-xl cursor-pointer relative"
          :style="{ color: isActive(tab.path) ? 'var(--brand)' : 'var(--text-muted)' }"
        >
          <span
            class="px-3.5 py-1 rounded-full flex items-center justify-center transition-colors relative"
            :style="isActive(tab.path) ? { background: 'var(--brand-soft)' } : undefined"
          >
            <component :is="tab.icon" class="w-5 h-5" />
            <span
              v-if="tab.badge && tab.badge > 0"
              class="absolute -top-1 -right-1 min-w-[16px] h-4 px-1 rounded-full text-[10px] font-bold flex items-center justify-center text-white"
              style="background: var(--crit)"
            >
              {{ tab.badge > 99 ? '99+' : tab.badge }}
            </span>
          </span>
          <span class="text-[11px]" :class="isActive(tab.path) ? 'font-semibold' : 'font-medium'">
            {{ tab.label }}
          </span>
        </button>
      </nav>
    </div>
  </div>
</template>

<script setup lang="ts">
import { computed, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { NBadge, NButton, NDropdown, NPopover, NSelect, useMessage } from 'naive-ui'
import {
  Activity, Bell, BellRing, Download, KeyRound, Moon, PanelLeftClose, PanelLeftOpen,
  Server, Settings, ShieldAlert, Sparkles, Sun, TerminalSquare
} from 'lucide-vue-next'
import { useAppStore } from '@/stores/app'

interface NavItem {
  path: string
  label: string
  icon: typeof Activity
  badge?: number
}

const store = useAppStore()
const router = useRouter()
const route = useRoute()
const message = useMessage()
const collapsed = ref(false)
const quickServerId = ref<string | null>(null)

const avatarLetter = computed(() => {
  const u = (store.user?.username || 'U').trim()
  return u ? u[0].toUpperCase() : 'U'
})

const mobileTabs = computed<NavItem[]>(() => [
  { path: '/dashboard', label: '主机', icon: Server },
  { path: '/workspace', label: '终端', icon: TerminalSquare },
  { path: '/agent', label: '助手', icon: Sparkles },
  { path: '/alerts', label: '告警', icon: ShieldAlert, badge: store.activeAlerts.length }
])

const navGroups = computed<Array<{ title: string; items: NavItem[] }>>(() => [
  {
    title: '监控与运维',
    items: [
      { path: '/dashboard', label: '主机与监控', icon: Activity },
      { path: '/workspace', label: 'SSH 终端', icon: TerminalSquare },
      { path: '/agent', label: 'AI 运维助手', icon: Sparkles }
    ]
  },
  {
    title: '资产与告警',
    items: [
      { path: '/servers', label: '主机管理', icon: Server },
      { path: '/credentials', label: 'SSH 凭证库', icon: KeyRound },
      { path: '/alerts', label: '告警中心', icon: ShieldAlert, badge: store.activeAlerts.length }
    ]
  },
  {
    title: '系统与分发',
    items: [
      { path: '/downloads', label: '客户端下载', icon: Download },
      { path: '/settings', label: '系统设置', icon: Settings }
    ]
  }
])

const currentMeta = computed(() => {
  const all = navGroups.value.flatMap((g) => g.items)
  if (route.path.startsWith('/servers/')) return { path: '/dashboard', label: '主机详情', icon: Server }
  return all.find((i) => route.path.startsWith(i.path)) || { path: '/dashboard', label: 'Homeport', icon: Server }
})

function isActive(p: string) {
  if (p === '/dashboard' && route.path.startsWith('/servers/')) return true
  return route.path === p || route.path.startsWith(p + '/')
}

function navigateTo(p: string) {
  router.push(p)
}

function handleQuickServer(id: string | null) {
  if (!id) return
  quickServerId.value = null
  router.push(`/servers/${id}`)
}

const userMenuOptions = [
  { label: '系统设置与 2FA', key: 'settings' },
  { label: '主机与分组管理', key: 'servers' },
  { label: 'SSH 凭证库', key: 'credentials' },
  { label: '下载多端客户端', key: 'downloads' },
  { type: 'divider', key: 'd1' },
  { label: '退出登录', key: 'logout' }
]

async function handleUserAction(key: string) {
  if (key === 'settings') {
    router.push('/settings')
  } else if (key === 'servers') {
    router.push('/servers')
  } else if (key === 'credentials') {
    router.push('/credentials')
  } else if (key === 'downloads') {
    router.push('/downloads')
  } else if (key === 'logout') {
    await store.logout()
    router.push('/login')
  }
}

async function requestBrowserNotify() {
  if (!('Notification' in window)) {
    message.warning('当前浏览器不支持桌面通知')
    return
  }
  const perm = await Notification.requestPermission()
  if (perm === 'granted') {
    message.success('已开启桌面实时告警通知')
  } else {
    message.info(`通知权限状态: ${perm}`)
  }
}
</script>
