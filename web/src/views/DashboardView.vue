<template>
  <div class="space-y-5">
    <!-- Top Fleet KPI Summary -->
    <div class="grid grid-cols-2 lg:grid-cols-4 gap-4">
      <div class="surface-card p-4">
        <div class="text-xs" style="color: var(--text-secondary)">纳管服务器总数</div>
        <div class="text-2xl font-semibold mono mt-1">{{ store.servers.length }}</div>
        <div class="text-xs mt-1 mono" style="color: var(--ok)">在线 {{ onlineCount }} / 离线 {{ offlineCount }}</div>
      </div>
      <div class="surface-card p-4">
        <div class="text-xs" style="color: var(--text-secondary)">活跃告警</div>
        <div class="text-2xl font-semibold mono mt-1" :style="{ color: store.activeAlerts.length > 0 ? 'var(--crit)' : 'var(--ok)' }">
          {{ store.activeAlerts.length }}
        </div>
        <div class="text-xs mt-1" style="color: var(--text-muted)">实时状态机评估</div>
      </div>
      <div class="surface-card p-4">
        <div class="text-xs" style="color: var(--text-secondary)">集群平均 CPU</div>
        <div class="text-2xl font-semibold mono mt-1">{{ avgCPU.toFixed(1) }}%</div>
        <div class="text-xs mt-1" style="color: var(--text-muted)">SSH 无侵入采样</div>
      </div>
      <div class="surface-card p-4">
        <div class="text-xs" style="color: var(--text-secondary)">集群平均内存</div>
        <div class="text-2xl font-semibold mono mt-1">{{ avgMem.toFixed(1) }}%</div>
        <div class="text-xs mt-1" style="color: var(--text-muted)">含 30 天历史归档</div>
      </div>
    </div>

    <!-- Filter Bar -->
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div class="flex flex-wrap items-center gap-2">
        <n-button size="small" :type="selectedGroup === '' ? 'primary' : 'default'" @click="selectedGroup = ''">全部主机</n-button>
        <n-button
          v-for="g in store.groups"
          :key="g.id"
          size="small"
          :type="selectedGroup === g.id ? 'primary' : 'default'"
          @click="selectedGroup = g.id"
        >
          {{ g.name }}
        </n-button>
      </div>
      <div class="flex items-center gap-2">
        <n-input v-model:value="keyword" size="small" placeholder="搜索主机名 / IP" clearable style="width: 220px" />
        <n-button size="small" @click="store.refreshFleet()">刷新</n-button>
        <n-button v-if="store.isAdmin" size="small" type="primary" @click="router.push('/servers')">添加服务器</n-button>
      </div>
    </div>

    <!-- Server Cards Grid -->
    <div v-if="filteredServers.length === 0" class="surface-card p-12 text-center space-y-3">
      <Server class="w-10 h-10 mx-auto" style="color: var(--text-muted)" />
      <div class="text-sm" style="color: var(--text-secondary)">暂无匹配的服务器，前往「凭证库」与「服务器管理」添加你的第一台 Linux 主机。</div>
      <n-button v-if="store.isAdmin" type="primary" size="small" @click="router.push('/servers')">立即配置</n-button>
    </div>

    <div v-else class="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 gap-4">
      <div
        v-for="s in filteredServers"
        :key="s.id"
        class="surface-card p-4 space-y-3 hover:border-sky-500/50 transition-colors"
      >
        <div class="flex items-start justify-between gap-2">
          <div class="min-w-0">
            <div class="flex items-center gap-2">
              <span class="w-2.5 h-2.5 rounded-full shrink-0" :style="{ background: statusColor(s.status) }"></span>
              <button @click="router.push(`/servers/${s.id}`)" class="text-sm font-semibold truncate hover:underline cursor-pointer">
                {{ s.name }}
              </button>
            </div>
            <div class="text-xs mono mt-0.5 truncate" style="color: var(--text-secondary)">
              {{ s.host }}:{{ s.port }} <span v-if="s.os_info">· {{ s.os_info }}</span>
            </div>
          </div>
          <div class="flex items-center gap-1 shrink-0">
            <n-button size="tiny" secondary @click="router.push(`/servers/${s.id}`)" title="监控详情">
              <template #icon><LineChart class="w-3.5 h-3.5" /></template>
            </n-button>
            <n-button v-if="store.canOperate" size="tiny" secondary type="primary" @click="openWorkspace(s.id)" title="打开 Shell 终端">
              <template #icon><Terminal class="w-3.5 h-3.5" /></template>
            </n-button>
            <n-button v-if="store.canOperate" size="tiny" secondary @click="openWorkspace(s.id, true)" title="AI 伴随诊断">
              <template #icon><Bot class="w-3.5 h-3.5" /></template>
            </n-button>
          </div>
        </div>

        <template v-if="s.latest_metrics">
          <div class="space-y-2 text-xs">
            <div>
              <div class="flex justify-between mb-1">
                <span style="color: var(--text-secondary)">CPU ({{ s.cpu_cores || '?' }}C)</span>
                <span class="mono">{{ s.latest_metrics.cpu_pct.toFixed(1) }}% · Load {{ s.latest_metrics.load1.toFixed(2) }}</span>
              </div>
              <div class="h-1.5 rounded-full overflow-hidden" style="background: var(--bg-elevated)">
                <div class="h-full rounded-full" :style="{ width: `${Math.min(100, s.latest_metrics.cpu_pct)}%`, background: barColor(s.latest_metrics.cpu_pct) }"></div>
              </div>
            </div>

            <div>
              <div class="flex justify-between mb-1">
                <span style="color: var(--text-secondary)">内存</span>
                <span class="mono">{{ formatBytes(s.latest_metrics.mem_used) }} / {{ formatBytes(s.latest_metrics.mem_total) }} ({{ s.latest_metrics.mem_pct.toFixed(1) }}%)</span>
              </div>
              <div class="h-1.5 rounded-full overflow-hidden" style="background: var(--bg-elevated)">
                <div class="h-full rounded-full" :style="{ width: `${Math.min(100, s.latest_metrics.mem_pct)}%`, background: barColor(s.latest_metrics.mem_pct) }"></div>
              </div>
            </div>

            <div>
              <div class="flex justify-between mb-1">
                <span style="color: var(--text-secondary)">磁盘总占用</span>
                <span class="mono">{{ formatBytes(s.latest_metrics.disk_used) }} / {{ formatBytes(s.latest_metrics.disk_total) }} ({{ s.latest_metrics.disk_pct.toFixed(1) }}%)</span>
              </div>
              <div class="h-1.5 rounded-full overflow-hidden" style="background: var(--bg-elevated)">
                <div class="h-full rounded-full" :style="{ width: `${Math.min(100, s.latest_metrics.disk_pct)}%`, background: barColor(s.latest_metrics.disk_pct) }"></div>
              </div>
            </div>
          </div>

          <div class="pt-2 border-t flex items-center justify-between text-[11px] mono" style="border-color: var(--border-subtle); color: var(--text-muted)">
            <span>↓ {{ formatRate(s.latest_metrics.net_rx_bps) }} / ↑ {{ formatRate(s.latest_metrics.net_tx_bps) }}</span>
            <span>Up {{ formatUptime(s.latest_metrics.uptime_sec) }}</span>
          </div>
        </template>
        <div v-else class="py-4 text-xs text-center mono" style="color: var(--text-muted)">
          等待首次 SSH 指标采样...
        </div>
      </div>
    </div>
  </div>
</template>

<script setup lang="ts">
import { computed, ref } from 'vue'
import { useRouter } from 'vue-router'
import { NButton, NInput } from 'naive-ui'
import { Bot, LineChart, Server, Terminal } from 'lucide-vue-next'
import { useAppStore } from '@/stores/app'
import { formatBytes, formatRate, formatUptime } from '@/api/client'

const store = useAppStore()
const router = useRouter()
const selectedGroup = ref('')
const keyword = ref('')

const filteredServers = computed(() => {
  return store.servers.filter((s) => {
    if (selectedGroup.value && s.group_id !== selectedGroup.value) return false
    if (keyword.value) {
      const q = keyword.value.toLowerCase()
      return s.name.toLowerCase().includes(q) || s.host.toLowerCase().includes(q)
    }
    return true
  })
})

const onlineCount = computed(() => store.servers.filter((s) => s.status === 'online').length)
const offlineCount = computed(() => store.servers.filter((s) => s.status === 'offline').length)

const avgCPU = computed(() => {
  const list = store.servers.filter((s) => s.latest_metrics)
  if (!list.length) return 0
  return list.reduce((acc, s) => acc + (s.latest_metrics?.cpu_pct || 0), 0) / list.length
})

const avgMem = computed(() => {
  const list = store.servers.filter((s) => s.latest_metrics)
  if (!list.length) return 0
  return list.reduce((acc, s) => acc + (s.latest_metrics?.mem_pct || 0), 0) / list.length
})

function statusColor(status: string) {
  if (status === 'online') return 'var(--ok)'
  if (status === 'offline') return 'var(--crit)'
  return 'var(--text-muted)'
}

function barColor(pct: number) {
  if (pct >= 85) return 'var(--crit)'
  if (pct >= 70) return 'var(--warn)'
  return 'var(--accent)'
}

function openWorkspace(serverId: string, openAgent = false) {
  router.push({ path: '/workspace', query: { server: serverId, agent: openAgent ? '1' : undefined } })
}
</script>
