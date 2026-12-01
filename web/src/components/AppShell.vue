<template>
  <div class="flex h-dvh overflow-hidden" style="background: var(--bg-canvas); color: var(--text-primary)">
    <!-- Desktop Left Navigation Rail -->
    <aside
      class="hidden lg:flex flex-col shrink-0 border-r transition-all duration-150"
      :class="collapsed ? 'w-[70px]' : 'w-60'"
      style="background: var(--bg-surface); border-color: var(--border-subtle)"
    >
      <div class="h-14 flex items-center gap-3 px-4 border-b" style="border-color: var(--border-subtle)">
        <div
          class="w-8 h-8 rounded-lg flex items-center justify-center p-1.5 shrink-0"
          style="background: #0A1B2A"
        >
          <img src="/homeport-mark-dark.svg" alt="Homeport" class="w-full h-full object-contain" />
        </div>
        <div v-if="!collapsed" class="min-w-0">
          <div class="text-sm font-semibold tracking-tight truncate">Homeport</div>
          <div class="text-xs mono truncate" style="color: var(--text-muted)">Ops &amp; MCP Control</div>
        </div>
      </div>

      <nav class="flex-1 py-4 px-2.5 space-y-5 overflow-y-auto" aria-label="主导航">
        <div v-for="group in navGroups" :key="group.title" class="space-y-1">
          <div
            v-if="!collapsed"
            class="px-2.5 pb-1 text-xs font-medium tracking-wider uppercase"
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
            class="w-full flex items-center gap-2.5 px-2.5 py-2 rounded-lg text-sm cursor-pointer border"
            :style="
              isActive(item.path)
                ? {
                    background: 'var(--bg-subtle)',
                    borderColor: 'var(--border-strong)',
                    color: 'var(--text-primary)',
                    fontWeight: 600
                  }
                : { borderColor: 'transparent', color: 'var(--text-secondary)' }
            "
          >
            <component
              :is="item.icon"
              class="w-4 h-4 shrink-0"
              :style="isActive(item.path) ? { color: 'var(--brand)' } : undefined"
            />
            <span v-if="!collapsed" class="truncate">{{ item.label }}</span>
            <span
              v-if="!collapsed && item.badge && item.badge > 0"
              class="ml-auto ops-badge ops-badge-crit mono"
            >
              {{ item.badge }}
            </span>
            <span
              v-else-if="!collapsed && isActive(item.path)"
              class="ml-auto w-1.5 h-1.5 rounded-full shrink-0"
              style="background: var(--brand)"
            />
          </button>
        </div>
      </nav>

      <div class="p-2.5 border-t flex items-center justify-between" style="border-color: var(--border-subtle)">
        <button
          type="button"
          @click="collapsed = !collapsed"
          class="p-2 rounded-lg hover:opacity-80 cursor-pointer"
          style="color: var(--text-secondary)"
          :aria-label="collapsed ? '展开侧边导航' : '收起侧边导航'"
          :title="collapsed ? '展开导航' : '收起导航'"
        >
          <PanelLeftOpen v-if="collapsed" class="w-4 h-4" />
          <PanelLeftClose v-else class="w-4 h-4" />
        </button>
        <div v-if="!collapsed" class="pr-1">
          <span class="ops-badge mono" :class="store.wsConnected ? 'ops-badge-ok' : 'ops-badge-warn'">
            <span
              class="w-1.5 h-1.5 rounded-full"
              :style="{ background: store.wsConnected ? 'var(--ok)' : 'var(--warn)' }"
            />
            {{ store.wsConnected ? 'LIVE' : 'RETRY' }}
          </span>
        </div>
      </div>
    </aside>

    <!-- Mobile Navigation Drawer -->
    <n-drawer v-model:show="mobileDrawer" placement="left" :width="264">
      <n-drawer-content title="Homeport" closable>
        <nav class="space-y-5" aria-label="移动端主导航">
          <div v-for="group in navGroups" :key="group.title" class="space-y-1">
            <div class="px-2 pb-1 text-xs font-medium uppercase" style="color: var(--text-muted)">
              {{ group.title }}
            </div>
            <button
              v-for="item in group.items"
              :key="item.path"
              type="button"
              @click="navigateTo(item.path)"
              class="w-full flex items-center gap-2.5 px-3 py-2.5 rounded-lg text-sm cursor-pointer border"
              :style="
                isActive(item.path)
                  ? {
                      background: 'var(--bg-subtle)',
                      borderColor: 'var(--border-strong)',
                      color: 'var(--text-primary)',
                      fontWeight: 600
                    }
                  : { borderColor: 'transparent', color: 'var(--text-secondary)' }
              "
            >
              <component
                :is="item.icon"
                class="w-4 h-4 shrink-0"
                :style="isActive(item.path) ? { color: 'var(--brand)' } : undefined"
              />
              <span class="truncate">{{ item.label }}</span>
              <span v-if="item.badge && item.badge > 0" class="ml-auto ops-badge ops-badge-crit mono">
                {{ item.badge }}
              </span>
              <span
                v-else-if="isActive(item.path)"
                class="ml-auto w-1.5 h-1.5 rounded-full shrink-0"
                style="background: var(--brand)"
              />
            </button>
          </div>
        </nav>
      </n-drawer-content>
    </n-drawer>

    <!-- Main Column -->
    <div class="flex-1 flex flex-col min-w-0 overflow-hidden">
      <!-- Top Header -->
      <header
        class="h-14 shrink-0 px-4 lg:px-6 border-b flex items-center justify-between gap-3"
        style="background: var(--bg-surface); border-color: var(--border-subtle)"
      >
        <div class="flex items-center gap-3 min-w-0">
          <button
            type="button"
            @click="mobileDrawer = true"
            class="lg:hidden p-2 rounded-lg cursor-pointer"
            style="color: var(--text-secondary)"
            aria-label="打开导航菜单"
          >
            <Menu class="w-5 h-5" />
          </button>
          <div class="flex items-center gap-2.5 min-w-0">
            <div
              class="hidden sm:flex w-7 h-7 rounded-md items-center justify-center shrink-0"
              style="background: var(--accent-soft); color: var(--accent)"
            >
              <component :is="currentMeta.icon" class="w-4 h-4" />
            </div>
            <div class="min-w-0">
              <h1 class="text-sm font-semibold truncate">{{ currentMeta.label }}</h1>
            </div>
          </div>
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

          <n-button quaternary size="small" @click="requestBrowserNotify" title="开启浏览器告警桌面通知" aria-label="开启浏览器通知">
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
                  class="p-2.5 rounded-lg border text-sm"
                  style="border-color: var(--border-subtle); background: var(--bg-elevated)"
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
            <n-button secondary size="small" class="mono">
              {{ store.user?.username }}<span class="hidden sm:inline"> · {{ store.user?.role }}</span>
            </n-button>
          </n-dropdown>
        </div>
      </header>

      <!-- Main Viewport -->
      <main class="flex-1 overflow-auto p-2.5 sm:p-4 lg:p-6">
        <slot />
      </main>
    </div>
  </div>
</template>

<script setup lang="ts">
import { computed, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { NBadge, NButton, NDrawer, NDrawerContent, NDropdown, NPopover, NSelect, useMessage } from 'naive-ui'
import {
  Activity, Bell, BellRing, Bot, Download, KeyRound, Menu, Moon, PanelLeftClose, PanelLeftOpen,
  Server, Settings, ShieldAlert, Sun, TerminalSquare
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
const mobileDrawer = ref(false)
const quickServerId = ref<string | null>(null)

const navGroups = computed<Array<{ title: string; items: NavItem[] }>>(() => [
  {
    title: '监控与运维',
    items: [
      { path: '/dashboard', label: '监控大盘', icon: Activity },
      { path: '/workspace', label: '终端工作台', icon: TerminalSquare },
      { path: '/agent', label: 'AI 运维助手', icon: Bot }
    ]
  },
  {
    title: '资产与告警',
    items: [
      { path: '/servers', label: '主机与分组', icon: Server },
      { path: '/credentials', label: 'SSH 凭证库', icon: KeyRound },
      { path: '/alerts', label: '告警中心', icon: ShieldAlert, badge: store.activeAlerts.length }
    ]
  },
  {
    title: '系统与分发',
    items: [
      { path: '/downloads', label: '客户端下载', icon: Download },
      { path: '/settings', label: '系统与 MCP', icon: Settings }
    ]
  }
])

const currentMeta = computed(() => {
  const all = navGroups.value.flatMap((g) => g.items)
  return all.find((i) => route.path.startsWith(i.path)) || { path: '/dashboard', label: 'Homeport', icon: Server }
})

function isActive(p: string) {
  return route.path === p || route.path.startsWith(p + '/')
}

function navigateTo(p: string) {
  mobileDrawer.value = false
  router.push(p)
}

function handleQuickServer(id: string | null) {
  if (!id) return
  quickServerId.value = null
  router.push(`/servers/${id}`)
}

const userMenuOptions = [
  { label: '系统设置与 2FA', key: 'settings' },
  { label: '下载多端客户端', key: 'downloads' },
  { type: 'divider', key: 'd1' },
  { label: '退出登录', key: 'logout' }
]

async function handleUserAction(key: string) {
  if (key === 'settings') {
    router.push('/settings')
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
