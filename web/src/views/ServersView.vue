<template>
  <div class="ops-page">
    <!-- Standardized Page Header -->
    <div class="ops-page-header">
      <div>
        <h2 class="ops-page-title">服务器主机与分组</h2>
        <p class="ops-page-subtitle">支持 SSH 跳板机 (ProxyJump)、自定义采集频率与保存前实时连通测试。</p>
      </div>
      <div class="flex flex-wrap items-center gap-2">
        <n-button size="small" secondary @click="router.push('/credentials')">管理凭证库</n-button>
        <n-button
          v-if="store.isAdmin && !store.servers.some((s) => s.is_local)"
          size="small"
          secondary
          type="primary"
          :loading="addingLocal"
          @click="addLocalHost"
        >
          一键纳管本机
        </n-button>
        <n-button v-if="store.isAdmin" type="primary" size="small" @click="openModal()">
          <template #icon><Plus class="w-3.5 h-3.5" /></template>
          添加服务器
        </n-button>
      </div>
    </div>

    <!-- Groups Bar -->
    <div class="surface-card p-4 flex flex-wrap items-center justify-between gap-3">
      <div class="flex flex-wrap items-center gap-2">
        <span class="text-sm font-medium mr-1" style="color: var(--text-secondary)">服务器分组:</span>
        <n-tag v-for="g in store.groups" :key="g.id" :closable="store.isAdmin" @close="deleteGroup(g.id)">{{ g.name }}</n-tag>
        <span v-if="store.groups.length === 0" class="text-sm" style="color: var(--text-muted)">暂无分组</span>
      </div>
      <div v-if="store.isAdmin" class="flex items-center gap-2">
        <n-input v-model:value="newGroupName" size="small" placeholder="输入新分组名称" class="w-40" @keyup.enter="createGroup" />
        <n-button size="small" secondary @click="createGroup">添加分组</n-button>
      </div>
    </div>

    <!-- Servers Table -->
    <div class="surface-card overflow-hidden">
      <n-data-table :columns="columns" :data="store.servers" :bordered="false" :scroll-x="780" />
    </div>

    <!-- Add/Edit Server Modal -->
    <n-modal v-model:show="showModal" preset="card" :title="editingId ? '编辑服务器' : '添加服务器'" style="width: 600px; max-width: 95vw">
      <n-form class="space-y-3">
        <n-alert v-if="!form.is_local && credentials.length === 0" type="warning" title="尚无可用 SSH 凭证">
          <div class="flex items-center justify-between gap-2 text-sm">
            <span>添加远程服务器前需要先创建一条 SSH 私钥或密码凭证（本机直管免凭证）。</span>
            <n-button size="tiny" type="primary" @click="goCreateCredential">前往创建凭证</n-button>
          </div>
        </n-alert>

        <n-form-item label="连接模式">
          <n-select
            :value="form.is_local ? 'local' : 'ssh'"
            :options="[
              { label: '远程 SSH 主机 (Linux / macOS / Windows)', value: 'ssh' },
              { label: '本机直管 (直接管理后端所在宿主机，免 SSH 凭证)', value: 'local' }
            ]"
            @update:value="(v) => (form.is_local = v === 'local')"
          />
        </n-form-item>

        <div class="grid grid-cols-1 sm:grid-cols-2 gap-3">
          <n-form-item label="显示名称">
            <n-input v-model:value="form.name" :placeholder="form.is_local ? '本机服务器' : 'prod-web-01'" />
          </n-form-item>
          <n-form-item label="所属分组">
            <n-select
              v-model:value="form.group_id"
              clearable
              placeholder="无分组"
              :options="store.groups.map((g) => ({ label: g.name, value: g.id }))"
            />
          </n-form-item>
        </div>

        <template v-if="!form.is_local">
          <div class="grid grid-cols-1 sm:grid-cols-3 gap-3">
            <n-form-item label="主机 IP / 域名" class="sm:col-span-2">
              <n-input v-model:value="form.host" placeholder="192.168.1.100" class="mono" />
            </n-form-item>
            <n-form-item label="SSH 端口">
              <n-input-number v-model:value="form.port" :min="1" :max="65535" class="w-full" />
            </n-form-item>
          </div>

          <div class="grid grid-cols-1 sm:grid-cols-2 gap-3">
            <n-form-item label="绑定 SSH 凭证">
              <n-select
                v-model:value="form.credential_id"
                placeholder="请选择凭证"
                :options="credentials.map((c) => ({ label: `${c.name} (${c.username})`, value: c.id }))"
              />
            </n-form-item>
            <n-form-item label="SSH 跳板机 (ProxyJump 可选)">
              <n-select
                v-model:value="form.jump_server_id"
                clearable
                placeholder="直连 (无跳板)"
                :options="store.servers.filter((s) => s.id !== editingId && !s.is_local).map((s) => ({ label: `${s.name} (${s.host})`, value: s.id }))"
              />
            </n-form-item>
          </div>
        </template>

        <div v-else class="p-2.5 rounded-lg text-xs border" style="border-color: var(--accent-border); background: var(--accent-soft); color: var(--text-primary)">
          将直接通过本机 Shell / PTY / 原生文件接口管理运行 Server Master 的宿主机，无需开放 SSH 服务或配置凭证。
        </div>

        <div class="grid grid-cols-1 sm:grid-cols-2 gap-3">
          <n-form-item label="系统类型">
            <n-select
              v-model:value="form.os_type"
              :disabled="form.is_local"
              :options="[
                { label: '自动识别 (推荐: Linux / macOS / Windows)', value: 'auto' },
                { label: 'Linux (Ubuntu / Debian / CentOS / Alpine)', value: 'linux' },
                { label: 'macOS (Apple Silicon / Intel 远程登录 SSH)', value: 'darwin' },
                { label: 'Windows (OpenSSH Server + PowerShell)', value: 'windows' }
              ]"
            />
          </n-form-item>
          <n-form-item label="监控采样间隔 (秒)">
            <n-input-number v-model:value="form.poll_interval_sec" :min="5" :max="3600" class="w-full" />
          </n-form-item>
        </div>
        <div v-if="!form.is_local && form.os_type === 'darwin'" class="p-2.5 rounded-lg text-xs border" style="border-color: var(--border-subtle); background: var(--bg-elevated); color: var(--text-secondary)">
          macOS 需开启「系统设置 → 通用 → 共享 → 远程登录 (SSH)」，凭证用户名填当前 macOS 账户名即可。
        </div>
        <div v-else-if="!form.is_local && form.os_type === 'windows'" class="p-2.5 rounded-lg text-xs border" style="border-color: var(--border-subtle); background: var(--bg-elevated); color: var(--text-secondary)">
          Windows 需启用系统内置「OpenSSH Server」服务（端口 22），凭证支持本地/域管理员账号（如 Administrator）或公钥（administrators_authorized_keys）。
        </div>
        <n-form-item label="备注">
          <n-input v-model:value="form.notes" placeholder="用途/区域" />
        </n-form-item>

        <div
          v-if="draftTestResult"
          class="p-3 rounded-lg text-sm mono border"
          :style="
            draftTestResult.ok
              ? { borderColor: 'var(--ok)', background: 'var(--ok-soft)', color: 'var(--ok)' }
              : { borderColor: 'var(--crit)', background: 'var(--crit-soft)', color: 'var(--crit)' }
          "
        >
          {{ draftTestResult.text }}
        </div>
      </n-form>
      <template #footer>
        <div class="flex items-center justify-between gap-2">
          <n-button :loading="testingDraft" @click="testDraftSSH">测试连接</n-button>
          <div class="flex gap-2">
            <n-button @click="showModal = false">取消</n-button>
            <n-button type="primary" :loading="saving" @click="save">保存</n-button>
          </div>
        </div>
      </template>
    </n-modal>
  </div>
</template>

<script setup lang="ts">
import { h, onMounted, reactive, ref } from 'vue'
import { useRouter } from 'vue-router'
import {
  NAlert, NButton, NDataTable, NForm, NFormItem, NInput, NInputNumber, NModal, NPopconfirm, NSelect, NTag, useMessage
} from 'naive-ui'
import { Plus } from 'lucide-vue-next'
import { apiFetch } from '@/api/client'
import { formatServerEndpoint, serverOSLabel, useAppStore, type ServerItem } from '@/stores/app'

const store = useAppStore()
const router = useRouter()
const message = useMessage()

const credentials = ref<Array<{ id: string; name: string; username: string }>>([])
const newGroupName = ref('')
const showModal = ref(false)
const saving = ref(false)
const addingLocal = ref(false)
const editingId = ref('')
const testingId = ref('')
const testingDraft = ref(false)
const draftTestResult = ref<{ ok: boolean; text: string } | null>(null)

const form = reactive({
  name: '',
  group_id: '' as string | null,
  host: '',
  port: 22,
  credential_id: '',
  jump_server_id: '' as string | null,
  is_local: false,
  os_type: 'auto',
  poll_interval_sec: 15,
  notes: ''
})

async function loadDeps() {
  await store.refreshFleet()
  if (store.canOperate) {
    credentials.value = await apiFetch('/api/v1/credentials')
  }
}

async function createGroup() {
  if (!newGroupName.value.trim()) return
  try {
    await apiFetch('/api/v1/server-groups', { method: 'POST', body: JSON.stringify({ name: newGroupName.value.trim() }) })
    newGroupName.value = ''
    await store.refreshFleet()
  } catch (e: any) {
    message.error(e.message)
  }
}

async function deleteGroup(id: string) {
  if (!store.isAdmin) return
  await apiFetch(`/api/v1/server-groups/${id}`, { method: 'DELETE' })
  await store.refreshFleet()
}

function goCreateCredential() {
  showModal.value = false
  router.push('/credentials')
}

async function addLocalHost() {
  addingLocal.value = true
  try {
    const created = await apiFetch<ServerItem>('/api/v1/servers', {
      method: 'POST',
      body: JSON.stringify({ name: '本机服务器', is_local: true, poll_interval_sec: 15 })
    })
    await apiFetch(`/api/v1/servers/${created.id}/collect`, { method: 'POST' }).catch(() => null)
    await store.refreshFleet()
    message.success('已纳管后端宿主机并完成首次采样')
  } catch (e: any) {
    message.error(e.message)
  } finally {
    addingLocal.value = false
  }
}

function openModal(s?: ServerItem) {
  editingId.value = s ? s.id : ''
  form.name = s?.name || ''
  form.group_id = s?.group_id || null
  form.host = s?.host || ''
  form.port = s?.port || 22
  form.credential_id = s?.credential_id || (credentials.value[0]?.id || '')
  form.jump_server_id = s?.jump_server_id || null
  form.is_local = Boolean(s?.is_local)
  form.os_type = s?.os_type || 'auto'
  form.poll_interval_sec = s?.poll_interval_sec || 15
  form.notes = s?.notes || ''
  draftTestResult.value = null
  showModal.value = true
}

async function testDraftSSH() {
  if (!form.is_local && (!form.host.trim() || !form.credential_id)) {
    message.warning('请先填写主机地址并选择 SSH 凭证')
    return
  }
  testingDraft.value = true
  draftTestResult.value = null
  try {
    const res = await apiFetch<{ ok: boolean; latency_ms?: number; uname?: string; error?: string }>(
      '/api/v1/servers/test-connection',
      {
        method: 'POST',
        body: JSON.stringify({
          host: form.host.trim(),
          port: form.port || 22,
          credential_id: form.credential_id,
          jump_server_id: form.jump_server_id || '',
          is_local: form.is_local
        })
      }
    )
    if (res.ok) {
      draftTestResult.value = { ok: true, text: `连接成功 (${res.latency_ms}ms): ${res.uname}` }
    } else {
      draftTestResult.value = { ok: false, text: `连接失败: ${res.error}` }
    }
  } catch (e: any) {
    draftTestResult.value = { ok: false, text: `请求失败: ${e.message}` }
  } finally {
    testingDraft.value = false
  }
}

async function save() {
  saving.value = true
  try {
    const payload = {
      ...form,
      group_id: form.group_id || '',
      jump_server_id: form.jump_server_id || ''
    }
    if (editingId.value) {
      await apiFetch(`/api/v1/servers/${editingId.value}`, { method: 'PUT', body: JSON.stringify(payload) })
    } else {
      await apiFetch('/api/v1/servers', { method: 'POST', body: JSON.stringify(payload) })
    }
    showModal.value = false
    message.success('服务器已保存')
    await store.refreshFleet()
  } catch (e: any) {
    message.error(e.message)
  } finally {
    saving.value = false
  }
}

async function testSSH(id: string) {
  testingId.value = id
  try {
    const res = await apiFetch<{ ok: boolean; latency_ms?: number; uname?: string; error?: string }>(`/api/v1/servers/${id}/test`, {
      method: 'POST'
    })
    if (res.ok) {
      message.success(`连接成功 (${res.latency_ms}ms): ${res.uname}`)
    } else {
      message.error(`连接失败: ${res.error}`)
    }
  } catch (e: any) {
    message.error(e.message)
  } finally {
    testingId.value = ''
  }
}

async function remove(id: string) {
  await apiFetch(`/api/v1/servers/${id}`, { method: 'DELETE' })
  await store.refreshFleet()
  message.success('已删除')
}

const columns = [
  {
    title: '名称',
    key: 'name',
    render: (r: ServerItem) =>
      h('div', { class: 'flex items-center gap-1.5 flex-wrap' }, [
        h('span', { class: 'font-medium' }, r.name),
        r.is_local ? h('span', { class: 'ops-badge ops-badge-info' }, '本机直管') : null
      ])
  },
  { title: '地址 / 模式', key: 'host', render: (r: ServerItem) => h('span', { class: 'mono text-xs' }, formatServerEndpoint(r)) },
  {
    title: '状态',
    key: 'status',
    render: (r: ServerItem) =>
      h(
        'span',
        {
          class: `ops-badge ${r.status === 'online' ? 'ops-badge-ok' : r.status === 'offline' ? 'ops-badge-crit' : 'ops-badge-neutral'}`
        },
        r.status === 'online' ? '在线' : r.status === 'offline' ? '离线' : r.status || '未知'
      )
  },
  { title: '系统', key: 'os_info', render: (r: ServerItem) => h('div', { class: 'flex items-center gap-1.5 flex-wrap' }, [
    h('span', { class: 'ops-badge ops-badge-info mono' }, serverOSLabel(r)),
    r.os_info ? h('span', { class: 'text-xs' }, r.os_info) : null
  ]) },
  {
    title: '操作',
    key: 'actions',
    render: (r: ServerItem) =>
      h('div', { class: 'flex gap-1.5 flex-wrap' }, [
        store.canOperate
          ? h(NButton, { size: 'small', loading: testingId.value === r.id, onClick: () => testSSH(r.id) }, () => (r.is_local ? '自检' : '测试 SSH'))
          : null,
        store.canOperate
          ? h(NButton, { size: 'small', type: 'primary', secondary: true, onClick: () => router.push({ path: '/workspace', query: { server: r.id } }) }, () => '终端')
          : null,
        store.isAdmin ? h(NButton, { size: 'small', onClick: () => openModal(r) }, () => '编辑') : null,
        store.isAdmin
          ? h(
              NPopconfirm,
              { onPositiveClick: () => remove(r.id) },
              {
                trigger: () => h(NButton, { size: 'small', type: 'error', secondary: true }, () => '删除'),
                default: () => '确认移除该服务器及其历史监控数据？'
              }
            )
          : null
      ])
  }
]

onMounted(loadDeps)
</script>
