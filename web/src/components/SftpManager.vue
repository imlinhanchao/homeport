<template>
  <div class="flex flex-col h-full min-h-0 p-2.5 space-y-2" style="background: var(--bg-surface)">
    <!-- Breadcrumbs & Actions Toolbar -->
    <div class="flex flex-wrap items-center justify-between gap-2">
      <div class="flex items-center gap-1.5 flex-1 min-w-[200px]">
        <n-button size="small" secondary @click="goUp" title="上一级目录" aria-label="返回上级目录">
          <template #icon><ArrowUp class="w-3.5 h-3.5" /></template>
        </n-button>
        <n-input v-model:value="currentPath" size="small" class="mono" @keyup.enter="loadDir(currentPath)" />
        <n-button size="small" secondary @click="loadDir(currentPath)">跳转</n-button>
      </div>
      <div class="flex items-center gap-1.5 flex-wrap">
        <n-button size="small" secondary @click="loadDir(currentPath)" title="刷新目录" aria-label="刷新目录">
          <template #icon><RefreshCw class="w-3.5 h-3.5" /></template>
        </n-button>
        <n-button size="small" secondary @click="openMkdir">
          <template #icon><FolderPlus class="w-3.5 h-3.5" /></template>
          <span class="hidden sm:inline">新建目录</span>
        </n-button>
        <label class="cursor-pointer">
          <input type="file" class="hidden" @change="handleUpload" />
          <n-button size="small" type="primary" tag="span">
            <template #icon><Upload class="w-3.5 h-3.5" /></template>
            上传
          </n-button>
        </label>
        <n-button v-if="closable" size="small" quaternary @click="emit('close')" title="收起 SFTP" aria-label="收起 SFTP">
          <template #icon><X class="w-3.5 h-3.5" /></template>
        </n-button>
      </div>
    </div>

    <!-- Interactive Breadcrumbs -->
    <div class="flex items-center gap-1 flex-wrap text-xs mono px-1" style="color: var(--text-muted)">
      <button type="button" class="hover:underline cursor-pointer" style="color: var(--accent)" @click="loadDir('/')">/</button>
      <template v-for="(seg, idx) in pathSegments" :key="seg.fullPath">
        <span>/</span>
        <button
          type="button"
          class="hover:underline cursor-pointer"
          :style="idx === pathSegments.length - 1 ? { color: 'var(--text-primary)', fontWeight: 600 } : { color: 'var(--accent)' }"
          @click="loadDir(seg.fullPath)"
        >
          {{ seg.name }}
        </button>
      </template>
    </div>

    <!-- File List -->
    <div class="flex-1 min-h-0 overflow-auto border rounded-lg" style="border-color: var(--border-subtle)">
      <table class="w-full text-sm">
        <thead class="sticky top-0 text-xs" style="background: var(--bg-elevated); color: var(--text-secondary)">
          <tr>
            <th class="text-left p-2 font-medium">名称</th>
            <th class="text-right p-2 font-medium">大小</th>
            <th class="text-left p-2 font-medium hidden sm:table-cell">权限</th>
            <th class="text-right p-2 font-medium">操作</th>
          </tr>
        </thead>
        <tbody>
          <tr v-if="loading">
            <td colspan="4" class="p-6 text-center text-sm" style="color: var(--text-muted)">加载中...</td>
          </tr>
          <tr v-else-if="entries.length === 0">
            <td colspan="4" class="p-6 text-center text-sm" style="color: var(--text-muted)">当前目录为空</td>
          </tr>
          <tr
            v-for="item in entries"
            :key="item.path"
            class="border-t"
            style="border-color: var(--border-subtle)"
          >
            <td class="p-2.5 mono">
              <button
                v-if="item.is_dir"
                type="button"
                class="hover:underline cursor-pointer flex items-center gap-2 font-medium"
                style="color: var(--accent)"
                @click="loadDir(item.path)"
              >
                <Folder class="w-4 h-4 shrink-0" />
                {{ item.name }}
              </button>
              <span v-else class="flex items-center gap-2">
                <FileText class="w-4 h-4 shrink-0" style="color: var(--text-muted)" />
                {{ item.name }}
              </span>
            </td>
            <td class="p-2 text-right mono text-xs" style="color: var(--text-secondary)">{{ item.is_dir ? '-' : formatBytes(item.size) }}</td>
            <td class="p-2 mono text-xs hidden sm:table-cell" style="color: var(--text-muted)">{{ item.mode_octal }}</td>
            <td class="p-2 text-right space-x-1.5 whitespace-nowrap">
              <n-button v-if="!item.is_dir" size="tiny" secondary type="primary" @click="editFile(item.path)">编辑</n-button>
              <n-button v-if="!item.is_dir" size="tiny" secondary @click="downloadFile(item.path)">下载</n-button>
              <n-button v-if="!isWindowsServer" size="tiny" quaternary @click="openChmod(item)">权限</n-button>
              <n-button size="tiny" quaternary @click="openRename(item)">重命名</n-button>
              <n-popconfirm @positive-click="removeItem(item.path)">
                <template #trigger>
                  <n-button size="tiny" type="error" quaternary>删除</n-button>
                </template>
                确认删除 {{ item.name }}？
              </n-popconfirm>
            </td>
          </tr>
        </tbody>
      </table>
    </div>

    <!-- Online Text Editor Modal -->
    <n-modal v-model:show="showEditor" preset="card" :title="`编辑文件: ${editorPath}`" style="width: 780px; max-width: 95vw">
      <n-input v-model:value="editorContent" type="textarea" :rows="18" class="mono text-sm" />
      <template #footer>
        <div class="flex justify-end gap-2">
          <n-button @click="showEditor = false">取消</n-button>
          <n-button type="primary" :loading="savingFile" @click="saveEditedFile">保存写入</n-button>
        </div>
      </template>
    </n-modal>

    <!-- Mkdir / Rename / Chmod Modal -->
    <n-modal v-model:show="promptState.show" preset="card" :title="promptState.title" style="max-width: 440px">
      <n-input v-model:value="promptState.value" class="mono" />
      <template #footer>
        <div class="flex justify-end gap-2">
          <n-button @click="promptState.show = false">取消</n-button>
          <n-button type="primary" @click="confirmPrompt">确认</n-button>
        </div>
      </template>
    </n-modal>
  </div>
</template>

<script setup lang="ts">
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { NButton, NInput, NModal, NPopconfirm, useMessage } from 'naive-ui'
import { ArrowUp, FileText, Folder, FolderPlus, RefreshCw, Upload, X } from 'lucide-vue-next'
import { apiFetch, formatBytes, getAccessToken } from '@/api/client'
import { detectServerOS, useAppStore } from '@/stores/app'

const props = defineProps<{ serverId: string; closable?: boolean }>()
const emit = defineEmits<{ (e: 'close'): void }>()
const store = useAppStore()
const message = useMessage()
const isWindowsServer = computed(() => detectServerOS(store.servers.find((s) => s.id === props.serverId)) === 'windows')

interface Entry {
  name: string
  path: string
  size: number
  mode_octal: string
  is_dir: boolean
}

const currentPath = ref('.')
const entries = ref<Entry[]>([])
const loading = ref(false)

const showEditor = ref(false)
const editorPath = ref('')
const editorContent = ref('')
const savingFile = ref(false)

const promptState = reactive({
  show: false,
  title: '',
  value: '',
  action: null as null | ((v: string) => Promise<void>)
})

const pathSegments = computed(() => {
  const norm = (currentPath.value || '').replace(/\\/g, '/').trim()
  if (!norm || norm === '.' || norm === '/') return []
  const winDrive = norm.match(/^\/?([A-Za-z]:)(?:\/(.*))?$/)
  if (winDrive) {
    const drive = winDrive[1]
    const rest = (winDrive[2] || '').split('/').filter(Boolean)
    const segs = [{ name: `${drive}/`, fullPath: `${drive}/` }]
    rest.forEach((name, i) => {
      segs.push({ name, fullPath: `${drive}/${rest.slice(0, i + 1).join('/')}` })
    })
    return segs
  }
  const parts = norm.split('/').filter(Boolean)
  return parts.map((name, i) => ({
    name,
    fullPath: '/' + parts.slice(0, i + 1).join('/')
  }))
})

async function loadDir(p = currentPath.value) {
  loading.value = true
  try {
    const res = await apiFetch<{ path: string; entries: Entry[] }>(`/api/v1/servers/${props.serverId}/sftp/list?path=${encodeURIComponent(p)}`)
    currentPath.value = res.path
    entries.value = res.entries || []
  } catch (e: any) {
    message.error(e.message)
  } finally {
    loading.value = false
  }
}

function goUp() {
  const norm = (currentPath.value || '').replace(/\\/g, '/').trim()
  if (!norm || norm === '/' || norm === '.') return
  const winDrive = norm.match(/^\/?([A-Za-z]:)\/?(.*)$/)
  if (winDrive) {
    const drive = winDrive[1]
    const parts = (winDrive[2] || '').split('/').filter(Boolean)
    if (parts.length === 0) return
    parts.pop()
    loadDir(parts.length ? `${drive}/${parts.join('/')}` : `${drive}/`)
    return
  }
  const parts = norm.split('/').filter(Boolean)
  parts.pop()
  loadDir('/' + parts.join('/'))
}

async function editFile(p: string) {
  try {
    const res = await apiFetch<{ content: string }>(`/api/v1/servers/${props.serverId}/sftp/read?path=${encodeURIComponent(p)}`)
    editorPath.value = p
    editorContent.value = res.content
    showEditor.value = true
  } catch (e: any) {
    message.error(e.message)
  }
}

async function saveEditedFile() {
  savingFile.value = true
  try {
    await apiFetch(`/api/v1/servers/${props.serverId}/sftp/write`, {
      method: 'POST',
      body: JSON.stringify({ path: editorPath.value, content: editorContent.value })
    })
    showEditor.value = false
    message.success('文件已保存')
    await loadDir()
  } catch (e: any) {
    message.error(e.message)
  } finally {
    savingFile.value = false
  }
}

function downloadFile(p: string) {
  const token = getAccessToken()
  window.open(`/api/v1/servers/${props.serverId}/sftp/download?path=${encodeURIComponent(p)}&token=${encodeURIComponent(token)}`, '_blank')
}

async function handleUpload(ev: Event) {
  const input = ev.target as HTMLInputElement
  const file = input.files?.[0]
  if (!file) return
  const fd = new FormData()
  fd.append('dir', currentPath.value)
  fd.append('file', file)
  try {
    await apiFetch(`/api/v1/servers/${props.serverId}/sftp/upload`, { method: 'POST', body: fd })
    message.success(`已上传 ${file.name}`)
    await loadDir()
  } catch (e: any) {
    message.error(e.message)
  } finally {
    input.value = ''
  }
}

function openMkdir() {
  promptState.title = '新建目录名称'
  promptState.value = `${currentPath.value.replace(/\/$/, '')}/new_dir`
  promptState.action = async (v) => {
    await apiFetch(`/api/v1/servers/${props.serverId}/sftp/mkdir`, { method: 'POST', body: JSON.stringify({ path: v }) })
    await loadDir()
  }
  promptState.show = true
}

function openRename(item: Entry) {
  promptState.title = `重命名 ${item.name}`
  promptState.value = item.path
  promptState.action = async (v) => {
    await apiFetch(`/api/v1/servers/${props.serverId}/sftp/rename`, { method: 'POST', body: JSON.stringify({ old_path: item.path, new_path: v }) })
    await loadDir()
  }
  promptState.show = true
}

function openChmod(item: Entry) {
  promptState.title = `修改权限 (八进制, 如 0755): ${item.name}`
  promptState.value = item.mode_octal
  promptState.action = async (v) => {
    await apiFetch(`/api/v1/servers/${props.serverId}/sftp/chmod`, { method: 'POST', body: JSON.stringify({ path: item.path, mode: v }) })
    await loadDir()
  }
  promptState.show = true
}

async function confirmPrompt() {
  if (!promptState.action) return
  try {
    await promptState.action(promptState.value)
    promptState.show = false
  } catch (e: any) {
    message.error(e.message)
  }
}

async function removeItem(p: string) {
  try {
    await apiFetch(`/api/v1/servers/${props.serverId}/sftp/remove?path=${encodeURIComponent(p)}`, { method: 'DELETE' })
    await loadDir()
  } catch (e: any) {
    message.error(e.message)
  }
}

watch(() => props.serverId, () => loadDir('.'))
onMounted(() => loadDir('.'))
</script>
