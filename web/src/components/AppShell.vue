<template>
  <div class="flex h-screen overflow-hidden" style="background: var(--bg-canvas); color: var(--text-primary)">
    <!-- Left Navigation Rail -->
    <aside
      class="flex flex-col shrink-0 border-r transition-all duration-150"
      :class="collapsed ? 'w-16' : 'w-56'"
      style="background: var(--bg-surface); border-color: var(--border-subtle)"
    >
      <div class="h-14 flex items-center gap-2.5 px-3.5 border-b" style="border-color: var(--border-subtle)">
        <div class="w-8 h-8 rounded-lg flex items-center justify-center shrink-0" style="background: var(--accent-soft); color: var(--accent)">
          <Server class="w-4 h-4" />
        </div>
        <div v-if="!collapsed" class="min-w-0">
          <div class="text-sm font-semibold tracking-tight truncate">Server Master</div>
          <div class="text-[11px] mono truncate" style="color: var(--text-muted)">Ops & MCP Control</div>
        </div>
      </div>

      <nav class="flex-1 py-3 px-2 space-y-1 overflow-y-auto">
        <button
          v-for="item in navItems"
          :key="item.path"
          @click="router.push(item.path)"
          class="w-full flex items-center gap-2.5 px-2.5 py-2 rounded-lg text-sm transition-colors cursor-pointer"
          :style="isActive(item.path) ? { background: 'var(--accent-soft)', color: 'var(--accent)', fontWeight: 600 } : { color: 'var(--text-secondary)' }"
        >
          <component :is="item.icon" class="w-4 h-4 shrink-0" />
          <span v-if="!collapsed" class="truncate">{{ item.label }}</span>
          <span
            v-if="!collapsed && item.badge && item.badge > 0"
            class="ml-auto px-1.5 py-0.5 text-[11px] rounded-full mono"
            style="background: rgba(239,68,68,0.18); color: var(--crit)"
          >
            {{ item.badge }}
          </span>
        </button>
      </nav>

      <div class="p-2 border-t flex items-center justify-between" style="border-color: var(--border-subtle)">
        <button
          @click="collapsed = !collapsed"
          class="p-2 rounded-lg hover:opacity-80 cursor-pointer"
          style="color: var(--text-secondary)"
          :title="collapsed ? '展开导航' : '收起导航'"
        >
          <PanelLeftOpen v-if="collapsed" class="w-4 h-4" />
          <PanelLeftClose v-else class="w-4 h-4" />
        </button>
        <div v-if="!collapsed" class="flex items-center gap-1.5 text-xs mono pr-2" :style="{ color: store.wsConnected ? 'var(--ok)' : 'var(--warn)' }">
          <span class="w-2 h-2 rounded-full" :style="{ background: store.wsConnected ? 'var(--ok)' : 'var(--warn)' }"></span>
          {{ store.wsConnected ? 'LIVE' : 'RETRY' }}
        </div>
      </div>
    </aside>

    <!-- Main Column -->
    <div class="flex-1 flex flex-col min-w-0 overflow-hidden">
      <!-- Top Header -->
      <header class="h-14 shrink-0 px-5 border-b flex items-center justify-between" style="background: var(--bg-surface); border-color: var(--border-subtle)">
        <div class="flex items-center gap-3">
          <h1 class="text-sm font-semibold tracking-wide">{{ currentTitle }}</h1>
        </div>
        <div class="flex items-center gap-2">
          <n-button quaternary size="small" @click="requestBrowserNotify" title="开启浏览器告警桌面通知">
            <template #icon><BellRing class="w-4 h-4" /></template>
          </n-button>

          <n-popover trigger="click" placement="bottom-end" :width="340">
            <template #trigger>
              <n-badge :value="store.unreadAlertCount" :max="99">
                <n-button quaternary size="small">
                  <template #icon><Bell class="w-4 h-4" /></template>
                </n-button>
              </n-badge>
            </template>
            <div class="space-y-2">
              <div class="flex items-center justify-between">
                <span class="text-sm font-semibold">实时告警 ({{ store.activeAlerts.length }})</span>
                <n-button text size="tiny" type="primary" @click="router.push('/alerts')">查看全部</n-button>
              </div>
              <div v-if="store.activeAlerts.length === 0" class="text-xs py-4 text-center" style="color: var(--text-muted)">
                当前无活跃告警
              </div>
              <div v-else class="max-h-64 overflow-y-auto space-y-2">
                <div v-for="a in store.activeAlerts.slice(0, 6)" :key="a.id" class="p-2 rounded border text-xs" style="border-color: var(--border-subtle)">
                  <div class="flex items-center justify-between font-medium">
                    <span class="text-red-400">{{ a.server_name }} · {{ a.rule_name }}</span>
                    <span class="mono">{{ a.severity }}</span>
                  </div>
                  <div class="mt-0.5" style="color: var(--text-secondary)">{{ a.message }}</div>
                </div>
              </div>
            </div>
          </n-popover>

          <n-button quaternary size="small" @click="store.toggleTheme()">
            <template #icon>
              <Sun v-if="store.darkMode" class="w-4 h-4" />
              <Moon v-else class="w-4 h-4" />
            </template>
          </n-button>

          <n-dropdown :options="userMenuOptions" @select="handleUserAction">
            <n-button quaternary size="small" class="mono">
              {{ store.user?.username }} ({{ store.user?.role }})
            </n-button>
          </n-dropdown>
        </div>
      </header>

      <!-- Main Viewport -->
      <main class="flex-1 overflow-auto p-5">
        <slot />
      </main>
    </div>
  </div>
</template>

<script setup lang="ts">
import { computed, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { NBadge, NButton, NDropdown, NPopover, useMessage } from 'naive-ui'
import {
  Activity, Bell, BellRing, Bot, Download, KeyRound, Moon, PanelLeftClose, PanelLeftOpen,
  Server, Settings, ShieldAlert, Sun, TerminalSquare
} from 'lucide-vue-next'
import { useAppStore } from '@/stores/app'

const store = useAppStore()
const router = useRouter()
const route = useRoute()
const message = useMessage()
const collapsed = ref(false)

const navItems = computed(() => [
  { path: '/dashboard', label: '监控大盘', icon: Activity },
  { path: '/workspace', label: '终端 & SFTP', icon: TerminalSquare },
  { path: '/agent', label: 'Linux AI Agent', icon: Bot },
  { path: '/servers', label: '服务器管理', icon: Server },
  { path: '/credentials', label: '凭证库', icon: KeyRound },
  { path: '/alerts', label: '告警中心', icon: ShieldAlert, badge: store.activeAlerts.length },
  { path: '/downloads', label: '客户端下载', icon: Download },
  { path: '/settings', label: '系统与 MCP', icon: Settings }
])

const currentTitle = computed(() => {
  const found = navItems.value.find((i) => route.path.startsWith(i.path))
  return found ? found.label : 'Server Master'
})

function isActive(p: string) {
  return route.path === p || route.path.startsWith(p + '/')
}

const userMenuOptions = [
  { label: '安全与 2FA 设置', key: 'settings' },
  { label: '退出登录', key: 'logout' }
]

async function handleUserAction(key: string) {
  if (key === 'settings') {
    router.push('/settings')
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
