<template>
  <div class="space-y-5">
    <!-- Groups Bar -->
    <div class="surface-card p-4 flex flex-wrap items-center justify-between gap-3">
      <div class="flex flex-wrap items-center gap-2">
        <span class="text-xs font-semibold mr-1" style="color: var(--text-secondary)">分组:</span>
        <n-tag v-for="g in store.groups" :key="g.id" closable @close="deleteGroup(g.id)">{{ g.name }}</n-tag>
        <n-input v-model:value="newGroupName" size="tiny" placeholder="新分组名" style="width: 130px" @keyup.enter="createGroup" />
        <n-button v-if="store.isAdmin" size="tiny" @click="createGroup">添加分组</n-button>
      </div>
      <n-button v-if="store.isAdmin" type="primary" size="small" @click="openModal()">添加服务器</n-button>
    </div>

    <!-- Servers Table -->
    <div class="surface-card overflow-hidden">
      <n-data-table :columns="columns" :data="store.servers" :bordered="false" />
    </div>

    <!-- Add/Edit Server Modal -->
    <n-modal v-model:show="showModal" preset="card" :title="editingId ? '编辑服务器' : '添加服务器'" style="max-width: 580px">
      <n-form class="space-y-3">
        <div class="grid grid-cols-2 gap-3">
          <n-form-item label="显示名称">
            <n-input v-model:value="form.name" placeholder="prod-web-01" />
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
        <div class="grid grid-cols-3 gap-3">
          <n-form-item label="主机 IP / 域名" class="col-span-2">
            <n-input v-model:value="form.host" placeholder="192.168.1.100" class="mono" />
          </n-form-item>
          <n-form-item label="SSH 端口">
            <n-input-number v-model:value="form.port" :min="1" :max="65535" class="w-full" />
          </n-form-item>
        </div>
        <div class="grid grid-cols-2 gap-3">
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
              :options="store.servers.filter((s) => s.id !== editingId).map((s) => ({ label: `${s.name} (${s.host})`, value: s.id }))"
            />
          </n-form-item>
        </div>
        <div class="grid grid-cols-2 gap-3">
          <n-form-item label="监控采样间隔 (秒)">
            <n-input-number v-model:value="form.poll_interval_sec" :min="5" :max="3600" class="w-full" />
          </n-form-item>
          <n-form-item label="备注">
            <n-input v-model:value="form.notes" placeholder="用途/区域" />
          </n-form-item>
        </div>
        <div
          v-if="draftTestResult"
          class="p-2.5 rounded text-xs mono border"
          :style="
            draftTestResult.ok
              ? { borderColor: 'var(--ok)', background: 'rgba(16,185,129,0.1)', color: 'var(--ok)' }
              : { borderColor: 'var(--crit)', background: 'rgba(239,68,68,0.1)', color: 'var(--crit)' }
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
import { NButton, NDataTable, NForm, NFormItem, NInput, NInputNumber, NModal, NPopconfirm, NSelect, NTag, useMessage } from 'naive-ui'
import { apiFetch } from '@/api/client'
import { useAppStore, type ServerItem } from '@/stores/app'

const store = useAppStore()
const router = useRouter()
const message = useMessage()

const credentials = ref<Array<{ id: string; name: string; username: string }>>([])
const newGroupName = ref('')
const showModal = ref(false)
const saving = ref(false)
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

function openModal(s?: ServerItem) {
  editingId.value = s ? s.id : ''
  form.name = s?.name || ''
  form.group_id = s?.group_id || null
  form.host = s?.host || ''
  form.port = s?.port || 22
  form.credential_id = s?.credential_id || (credentials.value[0]?.id || '')
  form.jump_server_id = s?.jump_server_id || null
  form.poll_interval_sec = s?.poll_interval_sec || 15
  form.notes = s?.notes || ''
  draftTestResult.value = null
  showModal.value = true
}

async function testDraftSSH() {
  if (!form.host.trim() || !form.credential_id) {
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
          jump_server_id: form.jump_server_id || ''
        })
      }
    )
    if (res.ok) {
      draftTestResult.value = { ok: true, text: `✓ 连接成功 (${res.latency_ms}ms): ${res.uname}` }
    } else {
      draftTestResult.value = { ok: false, text: `✗ 连接失败: ${res.error}` }
    }
  } catch (e: any) {
    draftTestResult.value = { ok: false, text: `✗ 请求失败: ${e.message}` }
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
  { title: '名称', key: 'name' },
  { title: '地址', key: 'host', render: (r: ServerItem) => h('span', { class: 'mono' }, `${r.host}:${r.port}`) },
  {
    title: '状态',
    key: 'status',
    render: (r: ServerItem) => h(NTag, { size: 'small', type: r.status === 'online' ? 'success' : r.status === 'offline' ? 'error' : 'default' }, () => r.status)
  },
  { title: '系统', key: 'os_info', render: (r: ServerItem) => r.os_info || '-' },
  {
    title: '操作',
    key: 'actions',
    render: (r: ServerItem) =>
      h('div', { class: 'flex gap-1.5 flex-wrap' }, [
        store.canOperate
          ? h(NButton, { size: 'tiny', loading: testingId.value === r.id, onClick: () => testSSH(r.id) }, () => '测试 SSH')
          : null,
        store.canOperate
          ? h(NButton, { size: 'tiny', type: 'primary', secondary: true, onClick: () => router.push({ path: '/workspace', query: { server: r.id } }) }, () => '终端')
          : null,
        store.isAdmin ? h(NButton, { size: 'tiny', onClick: () => openModal(r) }, () => '编辑') : null,
        store.isAdmin
          ? h(
              NPopconfirm,
              { onPositiveClick: () => remove(r.id) },
              {
                trigger: () => h(NButton, { size: 'tiny', type: 'error', secondary: true }, () => '删除'),
                default: () => '确认移除该服务器及其历史监控数据？'
              }
            )
          : null
      ])
  }
]

onMounted(loadDeps)
</script>
