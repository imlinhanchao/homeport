<template>
  <div
    class="px-2.5 sm:px-3.5 py-1 border-t flex items-center justify-between gap-3 text-[11px] mono overflow-x-auto no-scrollbar shrink-0 select-none"
    style="background: var(--bg-terminal); border-color: rgba(255, 255, 255, 0.08); color: rgba(255, 255, 255, 0.72)"
  >
    <div v-if="metrics" class="flex items-center gap-3 sm:gap-4 min-w-0">
      <!-- CPU -->
      <span
        class="inline-flex items-center gap-1.5 shrink-0"
        :title="`CPU ${metrics.cpu_pct.toFixed(1)}% · Load ${metrics.load1.toFixed(2)} / ${metrics.load5.toFixed(2)} / ${metrics.load15.toFixed(2)}`"
      >
        <Cpu class="w-3 h-3 shrink-0 opacity-75" />
        <span class="opacity-70">CPU</span>
        <span class="font-semibold" :style="{ color: pctColor(metrics.cpu_pct) }">
          {{ metrics.cpu_pct.toFixed(1) }}%
        </span>
        <span class="hidden md:inline opacity-55">L {{ metrics.load1.toFixed(2) }}</span>
      </span>

      <!-- Memory -->
      <span
        class="inline-flex items-center gap-1.5 shrink-0"
        :title="`内存 ${metrics.mem_pct.toFixed(1)}% (${formatBytes(metrics.mem_used)} / ${formatBytes(metrics.mem_total)})`"
      >
        <MemoryStick class="w-3 h-3 shrink-0 opacity-75" />
        <span class="opacity-70">内存</span>
        <span class="font-semibold" :style="{ color: pctColor(metrics.mem_pct) }">
          {{ metrics.mem_pct.toFixed(1) }}%
        </span>
        <span class="hidden sm:inline opacity-55">
          {{ formatBytes(metrics.mem_used) }}/{{ formatBytes(metrics.mem_total) }}
        </span>
      </span>

      <!-- Disk -->
      <span
        class="inline-flex items-center gap-1.5 shrink-0"
        :title="`磁盘 ${metrics.disk_pct.toFixed(1)}% (${formatBytes(metrics.disk_used)} / ${formatBytes(metrics.disk_total)})`"
      >
        <HardDrive class="w-3 h-3 shrink-0 opacity-75" />
        <span class="opacity-70">磁盘</span>
        <span class="font-semibold" :style="{ color: pctColor(metrics.disk_pct) }">
          {{ metrics.disk_pct.toFixed(1) }}%
        </span>
        <span class="hidden md:inline opacity-55">
          {{ formatBytes(metrics.disk_used) }}/{{ formatBytes(metrics.disk_total) }}
        </span>
      </span>

      <!-- Network -->
      <span
        class="inline-flex items-center gap-1.5 shrink-0"
        :title="`网络 入站 ${formatRate(metrics.net_rx_bps)} · 出站 ${formatRate(metrics.net_tx_bps)}`"
      >
        <ArrowDownUp class="w-3 h-3 shrink-0 opacity-75" />
        <span class="hidden sm:inline opacity-70">网络</span>
        <span style="color: var(--info)">↓{{ formatRate(metrics.net_rx_bps) }}</span>
        <span style="color: var(--ok)">↑{{ formatRate(metrics.net_tx_bps) }}</span>
      </span>
    </div>

    <div v-else class="flex items-center gap-1.5 opacity-60">
      <Cpu class="w-3 h-3 shrink-0" />
      <span>等待采集系统指标...</span>
    </div>

    <button
      type="button"
      class="inline-flex items-center gap-1 px-1.5 py-0.5 rounded hover:bg-white/10 transition-colors shrink-0 opacity-65 hover:opacity-100 cursor-pointer"
      :disabled="collecting"
      title="立即刷新系统指标"
      @click="collectNow"
    >
      <RefreshCw class="w-3 h-3" :class="{ 'animate-spin': collecting }" />
    </button>
  </div>
</template>

<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import { ArrowDownUp, Cpu, HardDrive, MemoryStick, RefreshCw } from 'lucide-vue-next'
import { apiFetch, formatBytes, formatRate } from '@/api/client'
import { useAppStore } from '@/stores/app'

const props = defineProps<{
  serverId: string
}>()

const store = useAppStore()
const collecting = ref(false)

const metrics = computed(() => {
  return store.servers.find((s) => s.id === props.serverId)?.latest_metrics ?? null
})

function pctColor(pct: number): string {
  if (pct >= 90) return 'var(--crit)'
  if (pct >= 70) return 'var(--warn)'
  return 'rgba(255, 255, 255, 0.92)'
}

async function collectNow() {
  if (!props.serverId || collecting.value) return
  collecting.value = true
  try {
    await apiFetch(`/api/v1/servers/${encodeURIComponent(props.serverId)}/collect`, { method: 'POST' })
    await store.refreshFleet()
  } catch {
    // ignore background collect failure
  } finally {
    collecting.value = false
  }
}

onMounted(() => {
  if (!metrics.value) {
    collectNow()
  }
})

watch(
  () => props.serverId,
  () => {
    if (!metrics.value) {
      collectNow()
    }
  }
)
</script>
