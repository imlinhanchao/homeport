<template>
  <div class="ops-page">
    <!-- Top Fleet KPI Summary -->
    <div class="grid grid-cols-2 lg:grid-cols-4 gap-3 sm:gap-4">
      <div class="ops-kpi-card">
        <div class="flex items-center justify-between gap-2">
          <span class="text-sm font-medium" style="color: var(--text-secondary)">纳管服务器总数</span>
          <div class="w-8 h-8 rounded-lg flex items-center justify-center" style="background: var(--accent-soft); color: var(--accent)">
            <Server class="w-4 h-4" />
          </div>
        </div>
        <div class="ops-kpi-value">{{ store.servers.length }}</div>
        <div class="text-xs mono" style="color: var(--ok)">在线 {{ onlineCount }} / 离线 {{ offlineCount }}</div>
      </div>

      <div class="ops-kpi-card">
        <div class="flex items-center justify-between gap-2">
          <span class="text-sm font-medium" style="color: var(--text-secondary)">活跃告警</span>
          <div
            class="w-8 h-8 rounded-lg flex items-center justify-center"
            :style="
              store.activeAlerts.length > 0
                ? { background: 'var(--crit-soft)', color: 'var(--crit)' }
                : { background: 'var(--ok-soft)', color: 'var(--ok)' }
            "
          >
            <ShieldAlert class="w-4 h-4" />
          </div>
        </div>
        <div class="ops-kpi-value" :style="{ color: store.activeAlerts.length > 0 ? 'var(--crit)' : 'var(--ok)' }">
          {{ store.activeAlerts.length }}
        </div>
        <div class="text-xs" style="color: var(--text-muted)">实时状态机评估</div>
      </div>

      <div class="ops-kpi-card">
        <div class="flex items-center justify-between gap-2">
          <span class="text-sm font-medium" style="color: var(--text-secondary)">集群平均 CPU</span>
          <div class="w-8 h-8 rounded-lg flex items-center justify-center" style="background: var(--info-soft); color: var(--info)">
            <Cpu class="w-4 h-4" />
          </div>
        </div>
        <div class="ops-kpi-value">{{ avgCPU.toFixed(1) }}%</div>
        <div class="text-xs" style="color: var(--text-muted)">SSH 无侵入采样</div>
      </div>

      <div class="ops-kpi-card">
        <div class="flex items-center justify-between gap-2">
          <span class="text-sm font-medium" style="color: var(--text-secondary)">集群平均内存</span>
          <div class="w-8 h-8 rounded-lg flex items-center justify-center" style="background: var(--ok-soft); color: var(--ok)">
            <HardDrive class="w-4 h-4" />
          </div>
        </div>
        <div class="ops-kpi-value">{{ avgMem.toFixed(1) }}%</div>
        <div class="text-xs" style="color: var(--text-muted)">含 30 天历史归档</div>
      </div>
    </div>

    <!-- Filter & View Mode Toolbar -->
    <div class="surface-card p-3 sm:p-3.5 flex flex-wrap items-center justify-between gap-2.5 sm:gap-3">
      <div class="flex items-center gap-2 overflow-x-auto no-scrollbar max-w-full">
        <n-button size="small" class="shrink-0" :type="selectedGroup === '' ? 'primary' : 'default'" @click="selectedGroup = ''">
          全部主机 ({{ store.servers.length }})
        </n-button>
        <n-button
          v-for="g in store.groups"
          :key="g.id"
          size="small"
          class="shrink-0"
          :type="selectedGroup === g.id ? 'primary' : 'default'"
          @click="selectedGroup = g.id"
        >
          {{ g.name }} ({{ countByGroup(g.id) }})
        </n-button>
      </div>

      <div class="flex flex-wrap items-center gap-2 w-full sm:w-auto">
        <n-input v-model:value="keyword" size="small" placeholder="搜索主机名 / IP..." clearable class="w-full sm:w-[210px]">
          <template #prefix><Search class="w-3.5 h-3.5" style="color: var(--text-muted)" /></template>
        </n-input>
        <n-button-group size="small">
          <n-button :type="viewMode === 'grid' ? 'primary' : 'default'" @click="viewMode = 'grid'" title="卡片视图" aria-label="卡片视图">
            <template #icon><LayoutGrid class="w-4 h-4" /></template>
          </n-button>
          <n-button :type="viewMode === 'table' ? 'primary' : 'default'" @click="viewMode = 'table'" title="表格视图" aria-label="表格视图">
            <template #icon><List class="w-4 h-4" /></template>
          </n-button>
        </n-button-group>
        <n-button size="small" secondary @click="store.refreshFleet()">
          <template #icon><RefreshCw class="w-3.5 h-3.5" /></template>
          刷新
        </n-button>
        <n-button v-if="store.isAdmin" size="small" type="primary" @click="router.push('/servers')">
          <template #icon><Plus class="w-3.5 h-3.5" /></template>
          添加服务器
        </n-button>
      </div>
    </div>

    <!-- Empty State -->
    <div v-if="filteredServers.length === 0" class="surface-card p-12 text-center space-y-3">
      <div class="w-12 h-12 rounded-full mx-auto flex items-center justify-center" style="background: var(--accent-soft); color: var(--accent)">
        <Server class="w-6 h-6" />
      </div>
      <div class="text-base font-semibold">暂无匹配的服务器</div>
      <div class="text-sm max-w-md mx-auto" style="color: var(--text-secondary)">
        前往「SSH 凭证库」添加私钥/密码凭证，并在「主机与分组」中纳管你的 Linux / macOS / Windows 服务器。
      </div>
      <div v-if="store.isAdmin" class="pt-1 flex justify-center gap-2">
        <n-button size="small" secondary @click="router.push('/credentials')">配置凭证</n-button>
        <n-button size="small" type="primary" @click="router.push('/servers')">添加服务器</n-button>
      </div>
    </div>

    <!-- Server Cards Grid -->
    <div v-else-if="viewMode === 'grid'" class="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 gap-4">
      <div
        v-for="s in filteredServers"
        :key="s.id"
        class="surface-card-interactive p-4 flex flex-col justify-between gap-4"
      >
        <div class="space-y-3">
          <div class="flex items-start justify-between gap-2">
            <div class="min-w-0">
              <div class="flex items-center gap-2 flex-wrap">
                <button
                  type="button"
                  @click="router.push(`/servers/${s.id}`)"
                  class="text-base font-semibold truncate hover:underline cursor-pointer text-left"
                >
                  {{ s.name }}
                </button>
                <span class="ops-badge" :class="statusBadgeClass(s.status)">
                  <span class="w-1.5 h-1.5 rounded-full" :style="{ background: statusColor(s.status) }" />
                  {{ statusLabel(s.status) }}
                </span>
                <span class="ops-badge ops-badge-neutral mono">{{ serverOSLabel(s) }}</span>
                <span v-if="s.is_local" class="ops-badge ops-badge-info">本机直管</span>
              </div>
              <div class="text-xs mono mt-1 truncate" style="color: var(--text-muted)">
                {{ formatServerEndpoint(s) }} <span v-if="s.os_info">· {{ s.os_info }}</span>
              </div>
            </div>

            <div class="flex items-center gap-1 shrink-0">
              <n-button size="small" quaternary @click="router.push(`/servers/${s.id}`)" title="监控详情" aria-label="监控详情">
                <template #icon><LineChart class="w-4 h-4" /></template>
              </n-button>
              <n-button v-if="store.canOperate" size="small" secondary type="primary" @click="openWorkspace(s.id)" title="打开 Shell 终端" aria-label="打开终端">
                <template #icon><Terminal class="w-4 h-4" /></template>
              </n-button>
              <n-button v-if="store.canOperate" size="small" quaternary @click="openWorkspace(s.id, false, true)" title="SFTP 文件管理" aria-label="SFTP 文件">
                <template #icon><FolderOpen class="w-4 h-4" /></template>
              </n-button>
              <n-button v-if="store.canOperate" size="small" quaternary @click="openWorkspace(s.id, true)" title="AI 伴随诊断" aria-label="AI 伴随诊断">
                <template #icon><Bot class="w-4 h-4" /></template>
              </n-button>
            </div>
          </div>

          <template v-if="s.latest_metrics">
            <div class="space-y-2.5 text-sm">
              <div>
                <div class="flex justify-between mb-1">
                  <span style="color: var(--text-secondary)">CPU ({{ s.cpu_cores || '?' }}C)</span>
                  <span class="mono text-xs" style="color: var(--text-primary)">
                    {{ s.latest_metrics.cpu_pct.toFixed(1) }}% · Load {{ s.latest_metrics.load1.toFixed(2) }}
                  </span>
                </div>
                <div class="ops-meter-track">
                  <div class="ops-meter-fill" :style="{ width: `${Math.min(100, s.latest_metrics.cpu_pct)}%`, background: barColor(s.latest_metrics.cpu_pct) }" />
                </div>
              </div>

              <div>
                <div class="flex justify-between mb-1">
                  <span style="color: var(--text-secondary)">内存</span>
                  <span class="mono text-xs" style="color: var(--text-primary)">
                    {{ formatBytes(s.latest_metrics.mem_used) }} / {{ formatBytes(s.latest_metrics.mem_total) }} ({{ s.latest_metrics.mem_pct.toFixed(1) }}%)
                  </span>
                </div>
                <div class="ops-meter-track">
                  <div class="ops-meter-fill" :style="{ width: `${Math.min(100, s.latest_metrics.mem_pct)}%`, background: barColor(s.latest_metrics.mem_pct) }" />
                </div>
              </div>

              <div>
                <div class="flex justify-between mb-1">
                  <span style="color: var(--text-secondary)">磁盘总占用</span>
                  <span class="mono text-xs" style="color: var(--text-primary)">
                    {{ formatBytes(s.latest_metrics.disk_used) }} / {{ formatBytes(s.latest_metrics.disk_total) }} ({{ s.latest_metrics.disk_pct.toFixed(1) }}%)
                  </span>
                </div>
                <div class="ops-meter-track">
                  <div class="ops-meter-fill" :style="{ width: `${Math.min(100, s.latest_metrics.disk_pct)}%`, background: barColor(s.latest_metrics.disk_pct) }" />
                </div>
              </div>
            </div>
          </template>
          <div v-else class="py-6 text-sm text-center mono" style="color: var(--text-muted)">
            等待首次 SSH 指标采样...
          </div>
        </div>

        <div
          v-if="s.latest_metrics"
          class="pt-2.5 border-t flex items-center justify-between text-xs mono"
          style="border-color: var(--border-subtle); color: var(--text-muted)"
        >
          <span>↓ {{ formatRate(s.latest_metrics.net_rx_bps) }} / ↑ {{ formatRate(s.latest_metrics.net_tx_bps) }}</span>
          <span>Up {{ formatUptime(s.latest_metrics.uptime_sec) }}</span>
        </div>
      </div>
    </div>

    <!-- Dense Table View -->
    <div v-else class="surface-card overflow-hidden">
      <n-data-table :columns="tableCols" :data="filteredServers" :bordered="false" :scroll-x="780" />
    </div>
  </div>
</template>

<script setup lang="ts">
import { computed, h, ref } from 'vue'
import { useRouter } from 'vue-router'
import { NButton, NButtonGroup, NDataTable, NInput } from 'naive-ui'
import {
  Bot, Cpu, FolderOpen, HardDrive, LayoutGrid, LineChart, List, Plus, RefreshCw, Search, Server, ShieldAlert, Terminal
} from 'lucide-vue-next'
import { formatServerEndpoint, serverOSLabel, useAppStore, type ServerItem } from '@/stores/app'
import { formatBytes, formatRate, formatUptime } from '@/api/client'

const store = useAppStore()
const router = useRouter()
const selectedGroup = ref('')
const keyword = ref('')
const viewMode = ref<'grid' | 'table'>('grid')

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

function countByGroup(groupId: string) {
  return store.servers.filter((s) => s.group_id === groupId).length
}

function statusColor(status: string) {
  if (status === 'online') return 'var(--ok)'
  if (status === 'offline') return 'var(--crit)'
  return 'var(--text-muted)'
}

function statusBadgeClass(status: string) {
  if (status === 'online') return 'ops-badge-ok'
  if (status === 'offline') return 'ops-badge-crit'
  return 'ops-badge-neutral'
}

function statusLabel(status: string) {
  if (status === 'online') return '在线'
  if (status === 'offline') return '离线'
  return status || '未知'
}

function barColor(pct: number) {
  if (pct >= 85) return 'var(--crit)'
  if (pct >= 70) return 'var(--warn)'
  return 'var(--accent)'
}

function openWorkspace(serverId: string, openAgent = false, openSftp = false) {
  router.push({
    path: '/workspace',
    query: {
      server: serverId,
      agent: openAgent ? '1' : undefined,
      sftp: openSftp ? '1' : undefined
    }
  })
}

const tableCols = [
  {
    title: '主机',
    key: 'name',
    render: (r: ServerItem) =>
      h('button', { class: 'font-semibold hover:underline cursor-pointer', onClick: () => router.push(`/servers/${r.id}`) }, r.name)
  },
  { title: '地址 / 模式', key: 'host', render: (r: ServerItem) => h('span', { class: 'mono text-xs' }, formatServerEndpoint(r)) },
  {
    title: '状态',
    key: 'status',
    render: (r: ServerItem) => h('span', { class: `ops-badge ${statusBadgeClass(r.status)}` }, statusLabel(r.status))
  },
  {
    title: 'CPU',
    key: 'cpu',
    render: (r: ServerItem) => h('span', { class: 'mono' }, r.latest_metrics ? `${r.latest_metrics.cpu_pct.toFixed(1)}%` : '-')
  },
  {
    title: '内存',
    key: 'mem',
    render: (r: ServerItem) => h('span', { class: 'mono' }, r.latest_metrics ? `${r.latest_metrics.mem_pct.toFixed(1)}%` : '-')
  },
  {
    title: '磁盘',
    key: 'disk',
    render: (r: ServerItem) => h('span', { class: 'mono' }, r.latest_metrics ? `${r.latest_metrics.disk_pct.toFixed(1)}%` : '-')
  },
  {
    title: '操作',
    key: 'actions',
    render: (r: ServerItem) =>
      h('div', { class: 'flex gap-1.5 flex-wrap' }, [
        h(NButton, { size: 'small', secondary: true, onClick: () => router.push(`/servers/${r.id}`) }, () => '详情'),
        store.canOperate
          ? h(NButton, { size: 'small', type: 'primary', secondary: true, onClick: () => openWorkspace(r.id) }, () => '终端')
          : null,
        store.canOperate
          ? h(NButton, { size: 'small', onClick: () => openWorkspace(r.id, true) }, () => 'AI 诊断')
          : null
      ])
  }
]
</script>
