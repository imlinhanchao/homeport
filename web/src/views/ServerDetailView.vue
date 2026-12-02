<template>
  <div v-if="server" class="ops-page">
    <!-- Hero Host Header -->
    <div class="ops-page-header">
      <div class="space-y-1.5 min-w-0">
        <div class="flex flex-wrap items-center gap-2.5">
          <n-button size="small" quaternary @click="router.push('/dashboard')" aria-label="返回监控大盘">
            <template #icon><ArrowLeft class="w-4 h-4" /></template>
            返回
          </n-button>
          <h2 class="text-xl font-semibold">{{ server.name }}</h2>
          <span class="ops-badge" :class="server.status === 'online' ? 'ops-badge-ok' : 'ops-badge-crit'">
            {{ server.status === 'online' ? '在线' : server.status }}
          </span>
          <span class="ops-badge ops-badge-info mono">{{ serverOSLabel(server) }}</span>
          <span v-if="server.is_local" class="ops-badge ops-badge-ok">本机直管</span>
          <span v-if="latest" class="ops-badge ops-badge-neutral mono">Up {{ formatUptime(latest.uptime_sec) }}</span>
        </div>
        <div class="text-sm mono flex flex-wrap gap-x-3 gap-y-1" style="color: var(--text-secondary)">
          <span>{{ formatServerEndpoint(server) }}</span>
          <span>· {{ server.os_info || serverOSLabel(server) }}</span>
          <span>· Kernel {{ server.kernel_info || '-' }}</span>
          <span>· {{ server.cpu_model || '-' }} ({{ server.cpu_cores }}C)</span>
        </div>
      </div>

      <div class="flex flex-wrap items-center gap-2">
        <n-button-group size="small">
          <n-button v-for="r in ['1h', '24h', '7d', '30d']" :key="r" :type="range === r ? 'primary' : 'default'" @click="changeRange(r)">
            {{ r }}
          </n-button>
        </n-button-group>
        <n-button v-if="store.canOperate" size="small" secondary @click="collectNow" :loading="collecting">
          <template #icon><Zap class="w-3.5 h-3.5" /></template>
          立即采样
        </n-button>
        <n-button v-if="store.canOperate" size="small" secondary @click="router.push({ path: '/workspace', query: { server: server.id, agent: '1' } })">
          <template #icon><Bot class="w-3.5 h-3.5" /></template>
          AI 诊断
        </n-button>
        <n-button v-if="store.canOperate" size="small" type="primary" @click="router.push({ path: '/workspace', query: { server: server.id } })">
          <template #icon><Terminal class="w-3.5 h-3.5" /></template>
          打开终端
        </n-button>
      </div>
    </div>

    <!-- Real-time Summary Strip -->
    <div v-if="latest" class="grid grid-cols-2 lg:grid-cols-4 gap-4">
      <div class="ops-kpi-card">
        <div class="text-sm" style="color: var(--text-secondary)">CPU &amp; Load1</div>
        <div class="ops-kpi-value">{{ latest.cpu_pct.toFixed(1) }}%</div>
        <div class="text-xs mono" style="color: var(--text-muted)">Load {{ latest.load1.toFixed(2) }} / {{ latest.load5.toFixed(2) }}</div>
      </div>
      <div class="ops-kpi-card">
        <div class="text-sm" style="color: var(--text-secondary)">内存占用</div>
        <div class="ops-kpi-value">{{ latest.mem_pct.toFixed(1) }}%</div>
        <div class="text-xs mono" style="color: var(--text-muted)">{{ formatBytes(latest.mem_used) }} / {{ formatBytes(latest.mem_total) }}</div>
      </div>
      <div class="ops-kpi-card">
        <div class="text-sm" style="color: var(--text-secondary)">磁盘总占用</div>
        <div class="ops-kpi-value">{{ latest.disk_pct.toFixed(1) }}%</div>
        <div class="text-xs mono" style="color: var(--text-muted)">{{ formatBytes(latest.disk_used) }} / {{ formatBytes(latest.disk_total) }}</div>
      </div>
      <div class="ops-kpi-card">
        <div class="text-sm" style="color: var(--text-secondary)">实时网络</div>
        <div class="text-lg font-semibold mono mt-1">↓ {{ formatRate(latest.net_rx_bps) }}</div>
        <div class="text-xs mono" style="color: var(--text-muted)">↑ {{ formatRate(latest.net_tx_bps) }}</div>
      </div>
    </div>

    <!-- Charts Grid -->
    <div class="grid grid-cols-1 lg:grid-cols-2 gap-4">
      <div class="surface-card p-5">
        <div class="text-base font-semibold mb-3">CPU &amp; 系统负载 (Load1)</div>
        <div ref="cpuChartRef" class="h-64 w-full"></div>
      </div>
      <div class="surface-card p-5">
        <div class="text-base font-semibold mb-3">内存与磁盘总占用使用率 (%)</div>
        <div ref="memChartRef" class="h-64 w-full"></div>
      </div>
      <div class="surface-card p-5">
        <div class="text-base font-semibold mb-3">网络带宽速率 (Rx / Tx)</div>
        <div ref="netChartRef" class="h-64 w-full"></div>
      </div>
      <div class="surface-card p-5 space-y-4">
        <div class="text-base font-semibold">磁盘读写 IO &amp; 挂载点明细</div>
        <div ref="ioChartRef" class="h-44 w-full"></div>
        <div v-if="latest?.disks?.length" class="space-y-3 pt-2 border-t" style="border-color: var(--border-subtle)">
          <div v-for="d in latest.disks" :key="d.mount" class="space-y-1 text-sm">
            <div class="flex items-center justify-between gap-2 mono">
              <span class="truncate font-medium">{{ d.mount }} <span class="text-xs" style="color: var(--text-muted)">({{ d.filesystem }})</span></span>
              <span class="text-xs shrink-0" style="color: var(--text-secondary)">
                {{ formatBytes(d.used_bytes) }} / {{ formatBytes(d.total_bytes) }} ({{ d.used_pct }}%)
              </span>
            </div>
            <div class="ops-meter-track">
              <div
                class="ops-meter-fill"
                :style="{
                  width: `${Math.min(100, d.used_pct)}%`,
                  background: d.used_pct >= 85 ? 'var(--crit)' : d.used_pct >= 70 ? 'var(--warn)' : 'var(--accent)'
                }"
              />
            </div>
          </div>
        </div>
      </div>
    </div>
  </div>
</template>

<script setup lang="ts">
import { onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { NButton, NButtonGroup, useMessage } from 'naive-ui'
import { ArrowLeft, Bot, Terminal, Zap } from 'lucide-vue-next'
import * as echarts from 'echarts'
import { apiFetch, formatBytes, formatRate, formatUptime } from '@/api/client'
import { formatServerEndpoint, serverOSLabel, useAppStore, type MetricsSample, type ServerItem } from '@/stores/app'

const route = useRoute()
const router = useRouter()
const store = useAppStore()
const message = useMessage()

const server = ref<ServerItem | null>(null)
const latest = ref<MetricsSample | null>(null)
const range = ref('1h')
const collecting = ref(false)
const lastLabels = ref<string[]>([])
const lastSeries = ref<{
  cpu: number[]
  load: number[]
  mem: number[]
  disk: number[]
  rx: number[]
  tx: number[]
  dr: number[]
  dw: number[]
} | null>(null)

const cpuChartRef = ref<HTMLElement>()
const memChartRef = ref<HTMLElement>()
const netChartRef = ref<HTMLElement>()
const ioChartRef = ref<HTMLElement>()
let charts: echarts.ECharts[] = []

function handleResize() {
  charts.forEach((c) => c.resize())
}

async function loadAll() {
  const id = String(route.params.id)
  const detail = await apiFetch<{ server: ServerItem; latest_metrics: MetricsSample | null }>(`/api/v1/servers/${id}`)
  server.value = detail.server
  latest.value = detail.latest_metrics
  await loadHistory()
}

async function changeRange(r: string) {
  range.value = r
  await loadHistory()
}

async function collectNow() {
  if (!server.value) return
  collecting.value = true
  try {
    latest.value = await apiFetch(`/api/v1/servers/${server.value.id}/collect`, { method: 'POST' })
    await loadHistory()
    message.success('采样完成')
  } catch (e: any) {
    message.error(e.message)
  } finally {
    collecting.value = false
  }
}

async function loadHistory() {
  if (!server.value) return
  const res = await apiFetch<{ resolution: string; points: any[] }>(`/api/v1/servers/${server.value.id}/metrics/history?range=${range.value}`)
  const pts = res.points || []
  lastLabels.value = pts.map((p) => new Date(p.ts * 1000).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }))
  const isRaw = res.resolution === 'raw'

  lastSeries.value = {
    cpu: pts.map((p) => Number((isRaw ? p.cpu_pct : p.cpu_avg).toFixed(2))),
    load: pts.map((p) => Number((isRaw ? p.load1 : p.load1_avg).toFixed(2))),
    mem: pts.map((p) => Number((isRaw ? p.mem_pct : p.mem_avg).toFixed(2))),
    disk: pts.map((p) => Number((isRaw ? p.disk_pct : p.disk_max).toFixed(2))),
    rx: pts.map((p) => Number(((isRaw ? p.net_rx_bps : p.net_rx_avg) / 1024).toFixed(2))),
    tx: pts.map((p) => Number(((isRaw ? p.net_tx_bps : p.net_tx_avg) / 1024).toFixed(2))),
    dr: pts.map((p) => Number(((isRaw ? p.disk_read_bps : p.disk_read_avg) / 1024).toFixed(2))),
    dw: pts.map((p) => Number(((isRaw ? p.disk_write_bps : p.disk_write_avg) / 1024).toFixed(2)))
  }
  drawCharts()
}

function drawCharts() {
  if (!lastSeries.value) return
  const d = lastSeries.value
  const labels = lastLabels.value
  const dark = store.darkMode
  renderChart(cpuChartRef.value, labels, [
    { name: 'CPU %', data: d.cpu, color: dark ? '#f2a33c' : '#d98218' },
    { name: 'Load1', data: d.load, color: dark ? '#38bdf8' : '#0284c7' }
  ])
  renderChart(memChartRef.value, labels, [
    { name: 'Mem %', data: d.mem, color: dark ? '#22c55e' : '#16a34a' },
    { name: 'Disk %', data: d.disk, color: dark ? '#38bdf8' : '#0284c7' }
  ])
  renderChart(netChartRef.value, labels, [
    { name: 'Rx KB/s', data: d.rx, color: dark ? '#38bdf8' : '#0284c7' },
    { name: 'Tx KB/s', data: d.tx, color: dark ? '#f2a33c' : '#d98218' }
  ])
  renderChart(ioChartRef.value, labels, [
    { name: 'Read KB/s', data: d.dr, color: dark ? '#22c55e' : '#16a34a' },
    { name: 'Write KB/s', data: d.dw, color: dark ? '#f59e0b' : '#d97706' }
  ])
}

function renderChart(el: HTMLElement | undefined, labels: string[], seriesList: Array<{ name: string; data: number[]; color: string }>) {
  if (!el) return
  let inst = echarts.getInstanceByDom(el)
  if (!inst) {
    inst = echarts.init(el)
    charts.push(inst)
  }
  const dark = store.darkMode
  const legendColor = dark ? '#a7b3c4' : '#475569'
  const axisLabelColor = dark ? '#6e7c91' : '#7b8798'
  const splitLineColor = dark ? 'rgba(167,179,196,0.12)' : 'rgba(15,20,27,0.07)'

  inst.setOption({
    backgroundColor: 'transparent',
    tooltip: {
      trigger: 'axis',
      backgroundColor: dark ? '#1a212c' : '#ffffff',
      borderColor: dark ? '#232c3a' : '#e3e7ee',
      textStyle: { color: dark ? '#f3f5f8' : '#0f141b', fontSize: 13 }
    },
    legend: { top: 0, textStyle: { color: legendColor, fontSize: 12 } },
    grid: { left: 46, right: 16, top: 34, bottom: 26 },
    xAxis: { type: 'category', data: labels, axisLabel: { color: axisLabelColor, fontSize: 12 } },
    yAxis: { type: 'value', splitLine: { lineStyle: { color: splitLineColor } }, axisLabel: { color: axisLabelColor, fontSize: 12 } },
    series: seriesList.map((s) => ({
      name: s.name,
      type: 'line',
      smooth: true,
      showSymbol: false,
      data: s.data,
      lineStyle: { color: s.color, width: 2 },
      itemStyle: { color: s.color },
      areaStyle: { color: s.color, opacity: dark ? 0.1 : 0.08 }
    }))
  })
}

watch(() => store.darkMode, drawCharts)

onMounted(() => {
  window.addEventListener('resize', handleResize)
  loadAll()
})

onBeforeUnmount(() => {
  window.removeEventListener('resize', handleResize)
  charts.forEach((c) => c.dispose())
  charts = []
})
</script>
