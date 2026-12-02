<template>
  <div class="ops-page">
    <!-- Compact Cluster Health Summary Strip -->
    <div class="surface-card px-4 py-3 flex flex-wrap items-center justify-between gap-3">
      <div class="flex items-center gap-3 min-w-0 flex-wrap">
        <span
          class="w-2.5 h-2.5 rounded-full shrink-0"
          :style="{
            background: onlineCount === store.servers.length && store.servers.length > 0 ? 'var(--ok)' : 'var(--brand)',
            boxShadow: '0 0 8px currentColor'
          }"
        />
        <div class="flex items-center gap-2.5 text-sm flex-wrap tabular-nums">
          <span class="font-semibold">在线 {{ onlineCount }}/{{ store.servers.length }}</span>
          <span style="color: var(--text-muted)">·</span>
          <span :style="{ color: avgCPU >= 80 ? 'var(--warn)' : 'var(--text-secondary)' }">
            平均 CPU <strong class="mono font-semibold">{{ avgCPU.toFixed(1) }}%</strong>
          </span>
          <span style="color: var(--text-muted)">·</span>
          <span :style="{ color: avgMem >= 85 ? 'var(--warn)' : 'var(--text-secondary)' }">
            平均内存 <strong class="mono font-semibold">{{ avgMem.toFixed(1) }}%</strong>
          </span>
        </div>
      </div>

      <div class="flex items-center gap-2 shrink-0">
        <button
          v-if="store.activeAlerts.length > 0"
          type="button"
          @click="router.push('/alerts')"
          class="ops-badge ops-badge-crit cursor-pointer"
        >
          <ShieldAlert class="w-3.5 h-3.5" />
          {{ store.activeAlerts.length }} 条告警
        </button>
        <span v-else class="ops-badge ops-badge-ok hidden sm:inline-flex">全集群正常</span>

        <n-button size="small" quaternary @click="store.refreshFleet()" title="刷新指标" aria-label="刷新指标">
          <template #icon><RefreshCw class="w-3.5 h-3.5" /></template>
        </n-button>
        <n-button v-if="store.isAdmin" size="small" type="primary" @click="router.push('/servers')">
          <template #icon><Plus class="w-3.5 h-3.5" /></template>
          <span class="hidden sm:inline">添加主机</span>
          <span class="sm:hidden">添加</span>
        </n-button>
      </div>
    </div>

    <!-- Search & Group Filter Pills -->
    <div class="flex flex-col sm:flex-row sm:items-center justify-between gap-2.5">
      <div class="flex items-center gap-1.5 overflow-x-auto no-scrollbar py-0.5">
        <button
          type="button"
          @click="selectedGroup = ''"
          class="px-3.5 py-1.5 rounded-full text-xs font-medium shrink-0 cursor-pointer"
          :style="
            selectedGroup === ''
              ? { background: 'var(--brand-soft)', color: 'var(--brand)', fontWeight: 600 }
              : { background: 'var(--bg-surface)', color: 'var(--text-secondary)' }
          "
        >
          全部 ({{ store.servers.length }})
        </button>
        <button
          v-for="g in store.groups"
          :key="g.id"
          type="button"
          @click="selectedGroup = g.id"
          class="px-3.5 py-1.5 rounded-full text-xs font-medium shrink-0 cursor-pointer"
          :style="
            selectedGroup === g.id
              ? { background: 'var(--brand-soft)', color: 'var(--brand)', fontWeight: 600 }
              : { background: 'var(--bg-surface)', color: 'var(--text-secondary)' }
          "
        >
          {{ g.name }} ({{ countByGroup(g.id) }})
        </button>
      </div>

      <div class="flex items-center gap-2 shrink-0">
        <n-input v-model:value="keyword" size="small" placeholder="搜索主机名称或 IP..." clearable class="w-full sm:w-[220px]">
          <template #prefix><Search class="w-3.5 h-3.5" style="color: var(--text-muted)" /></template>
        </n-input>
        <n-button-group size="small" class="hidden sm:inline-flex">
          <n-button :type="viewMode === 'grid' ? 'primary' : 'default'" @click="viewMode = 'grid'" title="卡片视图" aria-label="卡片视图">
            <template #icon><LayoutGrid class="w-4 h-4" /></template>
          </n-button>
          <n-button :type="viewMode === 'table' ? 'primary' : 'default'" @click="viewMode = 'table'" title="表格视图" aria-label="表格视图">
            <template #icon><List class="w-4 h-4" /></template>
          </n-button>
        </n-button-group>
      </div>
    </div>

    <!-- Empty State -->
    <div v-if="filteredServers.length === 0" class="surface-card p-12 text-center space-y-3">
      <div class="w-12 h-12 rounded-full mx-auto flex items-center justify-center" style="background: var(--brand-soft); color: var(--brand)">
        <Server class="w-6 h-6" />
      </div>
      <div class="text-base font-semibold">暂无匹配的主机</div>
      <div class="text-sm max-w-md mx-auto" style="color: var(--text-secondary)">
        前往「SSH 凭证库」添加私钥/密码凭证，并在「主机管理」中纳管你的 Linux / macOS / Windows 服务器。
      </div>
      <div v-if="store.isAdmin" class="pt-1 flex justify-center gap-2">
        <n-button size="small" secondary @click="router.push('/credentials')">配置凭证</n-button>
        <n-button size="small" type="primary" @click="router.push('/servers')">添加主机</n-button>
      </div>
    </div>

    <!-- Refined Host Cards -->
    <div v-else-if="viewMode === 'grid'" class="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 gap-3">
      <div
        v-for="s in filteredServers"
        :key="s.id"
        @click="router.push(`/servers/${s.id}`)"
        class="surface-card-interactive p-4 flex flex-col justify-between gap-3.5 cursor-pointer"
      >
        <div class="flex items-start justify-between gap-2.5">
          <div class="flex items-start gap-2.5 min-w-0">
            <span
              class="w-2.5 h-2.5 rounded-full shrink-0 mt-1.5"
              :style="{
                background: statusColor(s.status),
                boxShadow: s.status === 'online' ? '0 0 8px rgba(34,197,94,0.45)' : (s.status === 'offline' ? '0 0 8px rgba(239,68,68,0.45)' : 'none')
              }"
            />
            <div class="min-w-0">
              <div class="flex items-center gap-2 flex-wrap">
                <span class="text-[15px] font-semibold truncate">{{ s.name }}</span>
                <span
                  class="px-1.5 py-0.5 rounded text-[11px] font-medium mono"
                  style="background: var(--bg-elevated); color: var(--text-secondary)"
                >
                  {{ serverOSLabel(s) }}
                </span>
                <span v-if="s.is_local" class="ops-badge ops-badge-info">本机</span>
              </div>
              <div class="text-xs mono mt-0.5 truncate" style="color: var(--text-muted)">
                {{ formatServerEndpoint(s) }}<span v-if="s.os_info"> · {{ s.os_info }}</span>
              </div>
            </div>
          </div>

          <div v-if="store.canOperate" class="flex items-center gap-1 shrink-0" @click.stop>
            <n-button
              size="small"
              secondary
              type="primary"
              @click="openWorkspace(s.id)"
              title="打开 SSH 终端"
              aria-label="打开终端"
            >
              <template #icon><Terminal class="w-4 h-4" /></template>
            </n-button>
            <n-dropdown :options="hostMenuOptions" @select="(key) => handleHostAction(key, s)">
              <n-button size="small" quaternary aria-label="更多操作">
                <template #icon><MoreHorizontal class="w-4 h-4" /></template>
              </n-button>
            </n-dropdown>
          </div>
        </div>

        <template v-if="s.latest_metrics">
          <div class="grid grid-cols-3 gap-3 text-xs">
            <div class="space-y-1">
              <div class="flex items-center justify-between">
                <span style="color: var(--text-muted)">CPU</span>
                <span class="mono font-semibold" :style="{ color: pctTextColor(s.latest_metrics.cpu_pct) }">
                  {{ s.latest_metrics.cpu_pct.toFixed(0) }}%
                </span>
              </div>
              <div class="ops-meter-track">
                <div class="ops-meter-fill" :style="{ width: `${Math.min(100, s.latest_metrics.cpu_pct)}%`, background: barColor(s.latest_metrics.cpu_pct, 'var(--brand)') }" />
              </div>
            </div>

            <div class="space-y-1">
              <div class="flex items-center justify-between">
                <span style="color: var(--text-muted)">内存</span>
                <span class="mono font-semibold" :style="{ color: pctTextColor(s.latest_metrics.mem_pct) }">
                  {{ s.latest_metrics.mem_pct.toFixed(0) }}%
                </span>
              </div>
              <div class="ops-meter-track">
                <div class="ops-meter-fill" :style="{ width: `${Math.min(100, s.latest_metrics.mem_pct)}%`, background: barColor(s.latest_metrics.mem_pct, 'var(--ok)') }" />
              </div>
            </div>

            <div class="space-y-1">
              <div class="flex items-center justify-between">
                <span style="color: var(--text-muted)">磁盘</span>
                <span class="mono font-semibold" :style="{ color: pctTextColor(s.latest_metrics.disk_pct) }">
                  {{ s.latest_metrics.disk_pct.toFixed(0) }}%
                </span>
              </div>
              <div class="ops-meter-track">
                <div class="ops-meter-fill" :style="{ width: `${Math.min(100, s.latest_metrics.disk_pct)}%`, background: barColor(s.latest_metrics.disk_pct, 'var(--info)') }" />
              </div>
            </div>
          </div>

          <div
            class="pt-2 border-t flex items-center justify-between text-[11px] mono"
            style="border-color: color-mix(in srgb, var(--border-subtle) 65%, transparent); color: var(--text-muted)"
          >
            <span>↓ {{ formatRate(s.latest_metrics.net_rx_bps) }} / ↑ {{ formatRate(s.latest_metrics.net_tx_bps) }}</span>
            <span>Load {{ s.latest_metrics.load1.toFixed(2) }} · Up {{ formatUptime(s.latest_metrics.uptime_sec) }}</span>
          </div>
        </template>
        <div v-else class="py-3 text-xs mono" :style="{ color: s.status === 'offline' ? 'var(--crit)' : 'var(--text-muted)' }">
          {{ s.status === 'offline' ? 'SSH 连接不可达，点击查看详情' : '等待首次 SSH 指标采样...' }}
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
import { NButton, NButtonGroup, NDataTable, NDropdown, NInput } from 'naive-ui'
import {
  LayoutGrid, List, MoreHorizontal, Plus, RefreshCw, Search, Server, ShieldAlert, Terminal
} from 'lucide-vue-next'
import { formatServerEndpoint, serverOSLabel, useAppStore, type ServerItem } from '@/stores/app'
import { formatRate, formatUptime } from '@/api/client'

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

function barColor(pct: number, normalColor: string) {
  if (pct >= 85) return 'var(--crit)'
  if (pct >= 70) return 'var(--warn)'
  return normalColor
}

function pctTextColor(pct: number) {
  if (pct >= 85) return 'var(--crit)'
  return 'var(--text-secondary)'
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

const hostMenuOptions = [
  { label: '打开 SFTP 文件', key: 'sftp' },
  { label: 'AI 运维诊断', key: 'agent' },
  { label: '监控与硬件详情', key: 'detail' }
]

function handleHostAction(key: string, s: ServerItem) {
  if (key === 'sftp') openWorkspace(s.id, false, true)
  else if (key === 'agent') openWorkspace(s.id, true)
  else if (key === 'detail') router.push(`/servers/${s.id}`)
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
