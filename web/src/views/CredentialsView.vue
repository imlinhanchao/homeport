<template>
  <div class="ops-page">
    <div class="ops-page-header">
      <div>
        <h2 class="ops-page-title">SSH 凭证库 (AES-256-GCM 加密存储)</h2>
        <p class="ops-page-subtitle">凭证可被多台服务器复用；前端与 MCP 接口永不暴露明文私钥或密码。</p>
      </div>
      <n-button v-if="store.isAdmin" type="primary" size="small" @click="openModal()">
        <template #icon><Plus class="w-3.5 h-3.5" /></template>
        新建凭证
      </n-button>
    </div>

    <div class="surface-card overflow-hidden">
      <n-data-table :columns="columns" :data="credentials" :bordered="false" :scroll-x="680" />
    </div>

    <n-modal v-model:show="showModal" preset="card" :title="editingId ? '编辑凭证' : '新建凭证'" style="max-width: 560px">
      <n-form class="space-y-3">
        <n-form-item label="凭证名称">
          <n-input v-model:value="form.name" placeholder="例如：生产环境 Root 私钥" />
        </n-form-item>
        <div class="grid grid-cols-1 sm:grid-cols-2 gap-3">
          <n-form-item label="认证方式">
            <n-select
              v-model:value="form.auth_type"
              :options="[
                { label: 'SSH 私钥 (推荐)', value: 'private_key' },
                { label: 'SSH 密码', value: 'password' }
              ]"
            />
          </n-form-item>
          <n-form-item label="SSH 登录用户名">
            <n-input v-model:value="form.username" placeholder="root / ubuntu / admin / Administrator" class="mono" />
          </n-form-item>
        </div>
        <n-form-item v-if="form.auth_type === 'password'" :label="editingId ? 'SSH 密码 (留空保持不变)' : 'SSH 密码'">
          <n-input v-model:value="form.password" type="password" show-password-on="click" placeholder="输入密码" />
        </n-form-item>
        <template v-else>
          <n-form-item :label="editingId ? 'SSH 私钥 PEM (留空保持不变)' : 'SSH 私钥 (PEM/OpenSSH)'">
            <n-input v-model:value="form.private_key" type="textarea" :rows="5" placeholder="-----BEGIN OPENSSH PRIVATE KEY-----" class="mono" />
          </n-form-item>
          <n-form-item label="私钥口令 Passphrase (可选)">
            <n-input v-model:value="form.passphrase" type="password" show-password-on="click" placeholder="无口令请留空" />
          </n-form-item>
        </template>
        <n-form-item label="Sudo 提权密码 (可选，留空不修改)">
          <n-input v-model:value="form.sudo_password" type="password" show-password-on="click" placeholder="用于 Agent/MCP 提权执行" />
        </n-form-item>
        <n-form-item label="备注">
          <n-input v-model:value="form.description" placeholder="说明用途" />
        </n-form-item>
      </n-form>
      <template #footer>
        <div class="flex justify-end gap-2">
          <n-button @click="showModal = false">取消</n-button>
          <n-button type="primary" :loading="saving" @click="save">保存凭证</n-button>
        </div>
      </template>
    </n-modal>
  </div>
</template>

<script setup lang="ts">
import { h, onMounted, reactive, ref } from 'vue'
import { NButton, NDataTable, NForm, NFormItem, NInput, NModal, NPopconfirm, NSelect, useMessage } from 'naive-ui'
import { Plus } from 'lucide-vue-next'
import { apiFetch } from '@/api/client'
import { useAppStore } from '@/stores/app'

interface CredentialRow {
  id: string
  name: string
  auth_type: 'password' | 'private_key'
  username: string
  description: string
  has_password: boolean
  has_private_key: boolean
  has_passphrase: boolean
  has_sudo_password: boolean
}

const store = useAppStore()
const message = useMessage()
const credentials = ref<CredentialRow[]>([])
const showModal = ref(false)
const saving = ref(false)
const editingId = ref('')

const form = reactive({
  name: '',
  auth_type: 'private_key' as 'password' | 'private_key',
  username: 'root',
  password: '',
  private_key: '',
  passphrase: '',
  sudo_password: '',
  description: ''
})

async function load() {
  credentials.value = await apiFetch<CredentialRow[]>('/api/v1/credentials')
}

function openModal(row?: CredentialRow) {
  editingId.value = row ? row.id : ''
  form.name = row?.name || ''
  form.auth_type = row?.auth_type || 'private_key'
  form.username = row?.username || 'root'
  form.password = ''
  form.private_key = ''
  form.passphrase = ''
  form.sudo_password = ''
  form.description = row?.description || ''
  showModal.value = true
}

async function save() {
  saving.value = true
  try {
    const payload: Record<string, any> = {
      name: form.name,
      auth_type: form.auth_type,
      username: form.username,
      description: form.description
    }
    if (!editingId.value || form.password) payload.password = form.password
    if (!editingId.value || form.private_key) payload.private_key = form.private_key
    if (!editingId.value || form.passphrase) payload.passphrase = form.passphrase
    if (!editingId.value || form.sudo_password) payload.sudo_password = form.sudo_password

    if (editingId.value) {
      await apiFetch(`/api/v1/credentials/${editingId.value}`, { method: 'PUT', body: JSON.stringify(payload) })
    } else {
      await apiFetch('/api/v1/credentials', { method: 'POST', body: JSON.stringify(payload) })
    }
    showModal.value = false
    message.success('凭证已保存')
    await load()
  } catch (e: any) {
    message.error(e.message)
  } finally {
    saving.value = false
  }
}

async function remove(id: string) {
  try {
    await apiFetch(`/api/v1/credentials/${id}`, { method: 'DELETE' })
    message.success('已删除')
    await load()
  } catch (e: any) {
    message.error(e.message)
  }
}

const columns = [
  { title: '名称', key: 'name' },
  { title: '用户名', key: 'username', render: (r: CredentialRow) => h('span', { class: 'mono' }, r.username) },
  {
    title: '类型与加密状态',
    key: 'auth_type',
    render: (r: CredentialRow) =>
      h('div', { class: 'flex gap-1.5 flex-wrap' }, [
        h('span', { class: 'ops-badge ops-badge-info' }, r.auth_type === 'private_key' ? 'SSH 私钥' : 'SSH 密码'),
        r.has_sudo_password ? h('span', { class: 'ops-badge ops-badge-warn' }, '含 Sudo 密码') : null
      ])
  },
  { title: '说明', key: 'description', render: (r: CredentialRow) => r.description || '-' },
  {
    title: '操作',
    key: 'actions',
    render: (r: CredentialRow) =>
      store.isAdmin
        ? h('div', { class: 'flex gap-2' }, [
            h(NButton, { size: 'small', onClick: () => openModal(r) }, () => '编辑'),
            h(
              NPopconfirm,
              { onPositiveClick: () => remove(r.id) },
              {
                trigger: () => h(NButton, { size: 'small', type: 'error', secondary: true }, () => '删除'),
                default: () => '确认删除该凭证？'
              }
            )
          ])
        : '-'
  }
]

onMounted(load)
</script>
