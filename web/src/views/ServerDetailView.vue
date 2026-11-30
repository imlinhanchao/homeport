<template>
  <div v-if="server" class="space-y-5">
    <div class="surface-card p-4 flex flex-wrap items-center justify-between gap-4">
      <div>
        <div class="flex items-center gap-2">
          <n-button size="tiny" quaternary @click="router.push('/dashboard')">← 返回</n-button>
          <h2 class="text-lg font-semibold">{{ server.name }}</h2>
          <n-tag size="small" :type="server.status === 'online' ? 'success' : 'error'">{{ server.status }}</n-tag>
        </div>
        <div class="text-xs mono mt-1" style="color: var(--text-secondary)">
          {{ server.host }}:{{ server.port }} · {{ server.os_info || 'Linux' }} · Kernel {{ server.kernel_info || '-' }} · {{ server.cpu_model || '-' }} ({{ server.cpu_cores }}C)
        </div>
      </div>
      <div class="flex items-center gap-2">
        <n-button-group size="small">
          <n-button v-for="r in ['1h', '24h', '7d', '30d']" :key="r" :type="range === r ? 'primary' : 'default'" @click="changeRange(r)">
            {{ r }}
          </n-button>
        </n-button-group>
        <n-button v-if="store.canOperate" size="small" secondary @click="collectNow" :loading="collecting">立即采样</n-button>
        <n-button v-if="store.canOperate" size="small" type="primary" @click="router.push({ path: '/workspace', query: { server: server.id } })">打开终端</n-button>
      </div>
    </div>

    <div class="grid grid-cols-1 lg:grid-cols-2 gap-4">
      <div class="surface-card p-4">
        <div class="text-sm font-medium mb-2">CPU & 系统负载 (Load1)</div>
        <div ref="cpuChartRef" class="h-64 w-full"></div>
      </div>
      <div class="surface-card p-4">
        <div class="text-sm font-medium mb-2">内存与磁盘峰值使用率 (%)</div>
        <div ref="memChartRef" class="h-64 w-full"></div>
      </div>
      <div class="surface-card p-4">
        <div class="text-sm font-medium mb-2">网络带宽速率 (Rx / Tx)</div>
        <div ref="netChartRef" class="h-64 w-full"></div>
      </div>
      <div class="surface-card p-4">
        <div class="text-sm font-medium mb-2">磁盘读写 IO & 挂载点明细</div>
        <div ref="ioChartRef" class="h-44 w-full"></div>
        <div v-if="latest?.disks?.length" class="mt-2 space-y-1.5 text-xs">
          <div v-for="d in latest.disks" :key="d.mount" class="flex items-center justify-between mono">
            <span class="truncate">{{ d.mount }} ({{ d.filesystem }})</span>
            <span>{{ formatBytes(d.used_bytes) }} / {{ formatBytes(d.total_bytes) }} ({{ d.used_pct }}%)</span>
          </div>
        </div>
      </div>
    </div>
  </div>
</template>

<script setup lang="ts">
import { onBeforeUnmount, onMounted, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { NButton, NButtonGroup, NTag, useMessage } from 'naive-ui'
import * as echarts from 'echarts'
import { apiFetch, formatBytes } from '@/api/client'
import { useAppStore, type MetricsSample, type ServerItem } from '@/stores/app'

const route = useRoute()
const router = useRouter()
const store = useAppStore()
const message = useMessage()

const server = ref<ServerItem | null>(null)
const latest = ref<MetricsSample | null>(null)
const range = ref('1h')
const collecting = ref(false)

const cpuChartRef = ref<HTMLElement>()
const memChartRef = ref<HTMLElement>()
const netChartRef = ref<HTMLElement>()
const ioChartRef = ref<HTMLElement>()
let charts: echarts.ECharts[] = []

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
  const labels = pts.map((p) => new Date(p.ts * 1000).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }))
  const isRaw = res.resolution === 'raw'

  const cpuData = pts.map((p) => Number((isRaw ? p.cpu_pct : p.cpu_avg).toFixed(2)))
  const loadData = pts.map((p) => Number((isRaw ? p.load1 : p.load1_avg).toFixed(2)))
  const memData = pts.map((p) => Number((isRaw ? p.mem_pct : p.mem_avg).toFixed(2)))
  const diskData = pts.map((p) => Number((isRaw ? p.disk_pct : p.disk_max).toFixed(2)))
  const rxData = pts.map((p) => Number(((isRaw ? p.net_rx_bps : p.net_rx_avg) / 1024).toFixed(2)))
  const txData = pts.map((p) => Number(((isRaw ? p.net_tx_bps : p.net_tx_avg) / 1024).toFixed(2)))
  const drData = pts.map((p) => Number(((isRaw ? p.disk_read_bps : p.disk_read_avg) / 1024).toFixed(2)))
  const dwData = pts.map((p) => Number(((isRaw ? p.disk_write_bps : p.disk_write_avg) / 1024).toFixed(2)))

  renderChart(cpuChartRef.value, labels, [
    { name: 'CPU %', data: cpuData, color: '#38bdf8' },
    { name: 'Load1', data: loadData, color: '#f59e0b' }
  ])
  renderChart(memChartRef.value, labels, [
    { name: 'Mem %', data: memData, color: '#10b981' },
    { name: 'Disk %', data: diskData, color: '#818cf8' }
  ])
  renderChart(netChartRef.value, labels, [
    { name: 'Rx KB/s', data: rxData, color: '#38bdf8' },
    { name: 'Tx KB/s', data: txData, color: '#a855f7' }
  ])
  renderChart(ioChartRef.value, labels, [
    { name: 'Read KB/s', data: drData, color: '#10b981' },
    { name: 'Write KB/s', data: dwData, color: '#ef4444' }
  ])
}

function renderChart(el: HTMLElement | undefined, labels: string[], seriesList: Array<{ name: string; data: number[]; color: string }>) {
  if (!el) return
  let inst = echarts.getInstanceByDom(el)
  if (!inst) {
    inst = echarts.init(el)
    charts.push(inst)
  }
  inst.setOption({
    backgroundColor: 'transparent',
    tooltip: { trigger: 'axis' },
    legend: { top: 0, textStyle: { color: '#94a3b8' } },
    grid: { left: 42, right: 16, top: 32, bottom: 24 },
    xAxis: { type: 'category', data: labels, axisLabel: { color: '#64748b' } },
    yAxis: { type: 'value', splitLine: { lineStyle: { color: 'rgba(148,163,184,0.12)' } }, axisLabel: { color: '#64748b' } },
    series: seriesList.map((s) => ({
      name: s.name,
      type: 'line',
      smooth: true,
      showSymbol: false,
      data: s.data,
      lineStyle: { color: s.color, width: 2 },
      itemStyle: { color: s.color },
      areaStyle: { color: s.color, opacity: 0.08 }
    }))
  })
}

onMounted(loadAll)
onBeforeUnmount(() => {
  charts.forEach((c) => c.dispose())
  charts = []
})
</script>
