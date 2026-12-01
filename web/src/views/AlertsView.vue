<template>
  <div class="ops-page">
    <div class="ops-page-header">
      <div>
        <h2 class="ops-page-title">告警与通知中心</h2>
        <p class="ops-page-subtitle">支持指标防抖、告警冷却静默、恢复自动通知以及签名 Webhook 推送。</p>
      </div>
      <div class="flex flex-wrap items-center gap-2">
        <span class="ops-badge" :class="store.activeAlerts.length > 0 ? 'ops-badge-crit' : 'ops-badge-ok'">
          {{ store.activeAlerts.length > 0 ? `${store.activeAlerts.length} 条告警中` : '全部主机正常' }}
        </span>
        <n-button size="small" secondary @click="load">刷新</n-button>
      </div>
    </div>

    <div class="surface-card p-4">
      <n-tabs type="line" animated>
        <n-tab-pane name="events" tab="告警事件记录">
          <div class="space-y-3 pt-2">
            <div class="flex flex-wrap items-center justify-between gap-2">
              <n-button-group size="small">
                <n-button :type="filter === 'all' ? 'primary' : 'default'" @click="filter = 'all'">全部 ({{ store.alerts.length }})</n-button>
                <n-button :type="filter === 'firing' ? 'primary' : 'default'" @click="filter = 'firing'">告警中</n-button>
                <n-button :type="filter === 'resolved' ? 'primary' : 'default'" @click="filter = 'resolved'">已恢复</n-button>
              </n-button-group>
              <n-button v-if="store.canOperate" size="small" type="primary" secondary @click="ackAll">全部确认</n-button>
            </div>
            <div class="border rounded-lg overflow-hidden" style="border-color: var(--border-subtle)">
              <n-data-table :columns="eventCols" :data="filteredEvents" :bordered="false" :scroll-x="780" />
            </div>
          </div>
        </n-tab-pane>

        <n-tab-pane name="rules" tab="自定义告警规则">
          <div class="space-y-3 pt-2">
            <div class="flex justify-end">
              <n-button v-if="store.canOperate" type="primary" size="small" @click="openRuleModal()">
                <template #icon><Plus class="w-3.5 h-3.5" /></template>
                新建告警规则
              </n-button>
            </div>
            <div class="border rounded-lg overflow-hidden" style="border-color: var(--border-subtle)">
              <n-data-table :columns="ruleCols" :data="rules" :bordered="false" :scroll-x="740" />
            </div>
          </div>
        </n-tab-pane>

        <n-tab-pane name="channels" tab="Webhook 通知渠道">
          <div class="space-y-3 pt-2">
            <div class="flex justify-end">
              <n-button v-if="store.isAdmin" type="primary" size="small" @click="openChannelModal()">
                <template #icon><Plus class="w-3.5 h-3.5" /></template>
                添加 Webhook 渠道
              </n-button>
            </div>
            <div class="border rounded-lg overflow-hidden" style="border-color: var(--border-subtle)">
              <n-data-table :columns="channelCols" :data="channels" :bordered="false" :scroll-x="720" />
            </div>
          </div>
        </n-tab-pane>
      </n-tabs>
    </div>

    <!-- Rule Modal -->
    <n-modal v-model:show="showRuleModal" preset="card" :title="editingRuleId ? '编辑告警规则' : '新建告警规则'" style="max-width: 600px">
      <n-form class="space-y-3">
        <n-form-item label="规则名称">
          <n-input v-model:value="ruleForm.name" placeholder="例如：高内存占用告警" />
        </n-form-item>
        <div class="grid grid-cols-1 sm:grid-cols-2 gap-3">
          <n-form-item label="作用域">
            <n-select
              v-model:value="ruleForm.scope_type"
              :options="[
                { label: '全局所有服务器', value: 'global' },
                { label: '指定分组', value: 'group' },
                { label: '指定单台服务器', value: 'server' }
              ]"
            />
          </n-form-item>
          <n-form-item v-if="ruleForm.scope_type !== 'global'" label="目标对象">
            <n-select
              v-model:value="ruleForm.scope_id"
              :options="
                ruleForm.scope_type === 'group'
                  ? store.groups.map((g) => ({ label: g.name, value: g.id }))
                  : store.servers.map((s) => ({ label: s.name, value: s.id }))
              "
            />
          </n-form-item>
        </div>
        <div class="grid grid-cols-1 sm:grid-cols-3 gap-3">
          <n-form-item label="监控指标">
            <n-select
              v-model:value="ruleForm.metric"
              :options="[
                { label: 'CPU %', value: 'cpu_pct' },
                { label: '内存 %', value: 'mem_pct' },
                { label: '磁盘总占用 %', value: 'disk_pct' },
                { label: 'Load 1', value: 'load1' },
                { label: 'Load 5', value: 'load5' },
                { label: '入站速率 B/s', value: 'net_rx_bps' },
                { label: '出站速率 B/s', value: 'net_tx_bps' },
                { label: 'SSH 离线', value: 'offline' }
              ]"
              @update:value="onMetricChange"
            />
          </n-form-item>
          <n-form-item label="比较符">
            <n-select
              v-model:value="ruleForm.operator"
              :disabled="ruleForm.metric === 'offline'"
              :options="['>', '>=', '<', '<=', '=='].map((o) => ({ label: o, value: o }))"
            />
          </n-form-item>
          <n-form-item :label="currentMetricUnit ? `阈值 (${currentMetricUnit})` : '阈值'">
            <n-input-number v-model:value="ruleForm.threshold" :disabled="ruleForm.metric === 'offline'" class="w-full" />
          </n-form-item>
        </div>
        <div class="grid grid-cols-1 sm:grid-cols-3 gap-3">
          <n-form-item label="持续防抖 (秒)">
            <n-input-number v-model:value="ruleForm.duration_sec" :min="0" class="w-full" />
          </n-form-item>
          <n-form-item label="冷却静默 (秒)">
            <n-input-number v-model:value="ruleForm.cooldown_sec" :min="0" class="w-full" />
          </n-form-item>
          <n-form-item label="级别">
            <n-select
              v-model:value="ruleForm.severity"
              :options="[
                { label: 'warning', value: 'warning' },
                { label: 'critical', value: 'critical' },
                { label: 'info', value: 'info' }
              ]"
            />
          </n-form-item>
        </div>
        <n-form-item label="关联 Webhook 渠道">
          <n-select
            v-model:value="ruleForm.channel_ids"
            multiple
            :options="channels.map((c) => ({ label: c.name, value: c.id }))"
          />
        </n-form-item>
        <div class="ops-switch-card">
          <div>
            <div class="text-sm font-medium">启用告警规则</div>
            <div class="text-xs" style="color: var(--text-muted)">关闭后将暂停评估此规则</div>
          </div>
          <n-switch v-model:value="ruleForm.enabled">
            <template #checked>已启用</template>
            <template #unchecked>已停用</template>
          </n-switch>
        </div>
      </n-form>
      <template #footer>
        <div class="flex justify-end gap-2">
          <n-button @click="showRuleModal = false">取消</n-button>
          <n-button type="primary" @click="saveRule">保存</n-button>
        </div>
      </template>
    </n-modal>

    <!-- Channel Modal -->
    <n-modal v-model:show="showChannelModal" preset="card" title="Webhook 通知渠道" style="max-width: 520px">
      <n-form class="space-y-3">
        <n-form-item label="渠道名称">
          <n-input v-model:value="chForm.name" placeholder="例如：运维群 Webhook" />
        </n-form-item>
        <n-form-item label="回调 URL">
          <n-input v-model:value="chForm.url" placeholder="https://example.com/webhook" class="mono" />
        </n-form-item>
        <n-form-item label="HMAC 签名密钥 (可选)">
          <n-input v-model:value="chForm.secret" type="password" show-password-on="click" placeholder="用于 X-ServerMaster-Signature 验签" />
        </n-form-item>
        <div class="ops-switch-card">
          <div>
            <div class="text-sm font-medium">启用通知渠道</div>
            <div class="text-xs" style="color: var(--text-muted)">关闭后告警触发时不向此 Webhook 推送</div>
          </div>
          <n-switch v-model:value="chForm.enabled">
            <template #checked>已启用</template>
            <template #unchecked>已停用</template>
          </n-switch>
        </div>
      </n-form>
      <template #footer>
        <div class="flex justify-end gap-2">
          <n-button @click="showChannelModal = false">取消</n-button>
          <n-button type="primary" @click="saveChannel">保存</n-button>
        </div>
      </template>
    </n-modal>
  </div>
</template>

<script setup lang="ts">
import { computed, h, onMounted, reactive, ref } from 'vue'
import {
  NButton, NButtonGroup, NDataTable, NForm, NFormItem, NInput, NInputNumber, NModal, NPopconfirm, NSelect, NSwitch, NTabs, NTabPane, useMessage
} from 'naive-ui'
import { Plus } from 'lucide-vue-next'
import { apiFetch } from '@/api/client'
import { useAppStore, type AlertEventItem } from '@/stores/app'

const store = useAppStore()
const message = useMessage()

const filter = ref<'all' | 'firing' | 'resolved'>('all')
const rules = ref<any[]>([])
const channels = ref<any[]>([])

const showRuleModal = ref(false)
const editingRuleId = ref('')
const ruleForm = reactive({
  name: '',
  enabled: true,
  scope_type: 'global',
  scope_id: '',
  metric: 'cpu_pct',
  operator: '>',
  threshold: 85,
  duration_sec: 60,
  cooldown_sec: 300,
  severity: 'warning',
  channel_ids: [] as string[]
})

const showChannelModal = ref(false)
const editingChId = ref('')
const chForm = reactive({ name: '', url: '', secret: '', enabled: true })

const filteredEvents = computed(() => {
  if (filter.value === 'all') return store.alerts
  return store.alerts.filter((a) => a.status === filter.value)
})

async function load() {
  await store.refreshAlerts()
  rules.value = await apiFetch('/api/v1/alert-rules')
  if (store.canOperate) {
    channels.value = await apiFetch('/api/v1/notification-channels')
  }
}

async function ackOne(id: string) {
  await apiFetch(`/api/v1/alerts/${id}/ack`, { method: 'POST' })
  await store.refreshAlerts()
}

async function ackAll() {
  await apiFetch('/api/v1/alerts/ack-all', { method: 'POST' })
  await store.refreshAlerts()
}

const METRIC_DEFAULTS: Record<string, { name: string; operator: string; threshold: number; duration_sec: number; cooldown_sec: number; severity: string; unit: string }> = {
  cpu_pct: { name: 'CPU 使用率过高告警', operator: '>', threshold: 85, duration_sec: 60, cooldown_sec: 300, severity: 'warning', unit: '%' },
  mem_pct: { name: '内存使用率过高告警', operator: '>', threshold: 85, duration_sec: 60, cooldown_sec: 300, severity: 'warning', unit: '%' },
  disk_pct: { name: '磁盘空间不足告警', operator: '>', threshold: 90, duration_sec: 120, cooldown_sec: 1800, severity: 'critical', unit: '%' },
  load1: { name: '1分钟系统负载过高告警', operator: '>', threshold: 4, duration_sec: 60, cooldown_sec: 300, severity: 'warning', unit: '' },
  load5: { name: '5分钟系统负载过高告警', operator: '>', threshold: 3, duration_sec: 120, cooldown_sec: 300, severity: 'warning', unit: '' },
  net_rx_bps: { name: '入站带宽突增告警', operator: '>', threshold: 52428800, duration_sec: 30, cooldown_sec: 300, severity: 'warning', unit: 'B/s, 约50MB/s' },
  net_tx_bps: { name: '出站带宽突增告警', operator: '>', threshold: 52428800, duration_sec: 30, cooldown_sec: 300, severity: 'warning', unit: 'B/s, 约50MB/s' },
  offline: { name: '服务器 SSH 离线告警', operator: '==', threshold: 1, duration_sec: 30, cooldown_sec: 600, severity: 'critical', unit: '1=离线' }
}

const currentMetricUnit = computed(() => METRIC_DEFAULTS[ruleForm.metric]?.unit || '')

function onMetricChange(metric: string) {
  const preset = METRIC_DEFAULTS[metric]
  if (!preset) return
  const isPresetName = !ruleForm.name.trim() || Object.values(METRIC_DEFAULTS).some((p) => p.name === ruleForm.name.trim())
  if (!editingRuleId.value && isPresetName) {
    ruleForm.name = preset.name
  }
  ruleForm.operator = preset.operator
  ruleForm.threshold = preset.threshold
  ruleForm.duration_sec = preset.duration_sec
  ruleForm.cooldown_sec = preset.cooldown_sec
  ruleForm.severity = preset.severity
}

function openRuleModal(r?: any) {
  editingRuleId.value = r?.id || ''
  const def = METRIC_DEFAULTS[r?.metric || 'cpu_pct'] || METRIC_DEFAULTS.cpu_pct
  Object.assign(ruleForm, {
    name: r?.name || def.name,
    enabled: r ? r.enabled : true,
    scope_type: r?.scope_type || 'global',
    scope_id: r?.scope_id || '',
    metric: r?.metric || 'cpu_pct',
    operator: r?.operator || def.operator,
    threshold: r?.threshold ?? def.threshold,
    duration_sec: r?.duration_sec ?? def.duration_sec,
    cooldown_sec: r?.cooldown_sec ?? def.cooldown_sec,
    severity: r?.severity || def.severity,
    channel_ids: r?.channel_ids || []
  })
  showRuleModal.value = true
}

async function saveRule() {
  try {
    if (editingRuleId.value) {
      await apiFetch(`/api/v1/alert-rules/${editingRuleId.value}`, { method: 'PUT', body: JSON.stringify(ruleForm) })
    } else {
      await apiFetch('/api/v1/alert-rules', { method: 'POST', body: JSON.stringify(ruleForm) })
    }
    showRuleModal.value = false
    await load()
    message.success('规则已保存')
  } catch (e: any) {
    message.error(e.message)
  }
}

async function deleteRule(id: string) {
  await apiFetch(`/api/v1/alert-rules/${id}`, { method: 'DELETE' })
  await load()
}

function openChannelModal(c?: any) {
  editingChId.value = c?.id || ''
  chForm.name = c?.name || ''
  chForm.url = c?.url || ''
  chForm.secret = ''
  chForm.enabled = c ? c.enabled : true
  showChannelModal.value = true
}

async function saveChannel() {
  try {
    const payload: any = { name: chForm.name, type: 'webhook', url: chForm.url, enabled: chForm.enabled }
    if (!editingChId.value || chForm.secret) payload.secret = chForm.secret
    if (editingChId.value) {
      await apiFetch(`/api/v1/notification-channels/${editingChId.value}`, { method: 'PUT', body: JSON.stringify(payload) })
    } else {
      await apiFetch('/api/v1/notification-channels', { method: 'POST', body: JSON.stringify(payload) })
    }
    showChannelModal.value = false
    await load()
    message.success('渠道已保存')
  } catch (e: any) {
    message.error(e.message)
  }
}

async function testChannel(id: string) {
  const res = await apiFetch<{ ok: boolean; error?: string }>(`/api/v1/notification-channels/${id}/test`, { method: 'POST' })
  if (res.ok) message.success('测试 Webhook 发送成功')
  else message.error(`发送失败: ${res.error}`)
}

async function deleteChannel(id: string) {
  await apiFetch(`/api/v1/notification-channels/${id}`, { method: 'DELETE' })
  await load()
}

const eventCols = [
  {
    title: '状态',
    key: 'status',
    render: (r: AlertEventItem) =>
      h('span', { class: `ops-badge ${r.status === 'firing' ? 'ops-badge-crit' : 'ops-badge-ok'}` }, r.status === 'firing' ? '告警中' : '已恢复')
  },
  { title: '主机', key: 'server_name' },
  { title: '规则', key: 'rule_name' },
  { title: '信息', key: 'message' },
  {
    title: '触发时间',
    key: 'fired_at',
    render: (r: AlertEventItem) => h('span', { class: 'mono text-xs' }, new Date(r.fired_at * 1000).toLocaleString())
  },
  {
    title: '操作',
    key: 'ack',
    render: (r: AlertEventItem) =>
      r.acked
        ? h('span', { class: 'ops-badge ops-badge-neutral' }, '已确认')
        : store.canOperate
          ? h(NButton, { size: 'small', onClick: () => ackOne(r.id) }, () => '确认')
          : '-'
  }
]

const ruleCols = [
  { title: '规则名称', key: 'name' },
  { title: '作用域', key: 'scope_type' },
  { title: '条件', key: 'metric', render: (r: any) => h('span', { class: 'mono' }, `${r.metric} ${r.operator} ${r.threshold} (${r.duration_sec}s)`) },
  {
    title: '级别',
    key: 'severity',
    render: (r: any) =>
      h('span', { class: `ops-badge ${r.severity === 'critical' ? 'ops-badge-crit' : r.severity === 'warning' ? 'ops-badge-warn' : 'ops-badge-info'}` }, r.severity)
  },
  {
    title: '状态',
    key: 'enabled',
    render: (r: any) => h('span', { class: `ops-badge ${r.enabled ? 'ops-badge-ok' : 'ops-badge-neutral'}` }, r.enabled ? '已启用' : '已停用')
  },
  {
    title: '操作',
    key: 'actions',
    render: (r: any) =>
      store.canOperate
        ? h('div', { class: 'flex gap-2' }, [
            h(NButton, { size: 'small', onClick: () => openRuleModal(r) }, () => '编辑'),
            h(
              NPopconfirm,
              { onPositiveClick: () => deleteRule(r.id) },
              {
                trigger: () => h(NButton, { size: 'small', type: 'error', secondary: true }, () => '删除'),
                default: () => '删除规则？'
              }
            )
          ])
        : '-'
  }
]

const channelCols = [
  { title: '渠道名', key: 'name' },
  { title: 'URL', key: 'url', render: (r: any) => h('span', { class: 'mono text-xs' }, r.url) },
  {
    title: '状态',
    key: 'enabled',
    render: (r: any) => h('span', { class: `ops-badge ${r.enabled ? 'ops-badge-ok' : 'ops-badge-neutral'}` }, r.enabled ? '已启用' : '已停用')
  },
  {
    title: '操作',
    key: 'actions',
    render: (r: any) =>
      store.isAdmin
        ? h('div', { class: 'flex gap-2' }, [
            h(NButton, { size: 'small', onClick: () => testChannel(r.id) }, () => '测试发送'),
            h(NButton, { size: 'small', onClick: () => openChannelModal(r) }, () => '编辑'),
            h(NButton, { size: 'small', type: 'error', secondary: true, onClick: () => deleteChannel(r.id) }, () => '删除')
          ])
        : '-'
  }
]

onMounted(load)
</script>
