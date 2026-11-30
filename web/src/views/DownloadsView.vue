<template>
  <div :class="isEmbedded ? 'space-y-5' : 'min-h-screen p-6 max-w-6xl mx-auto space-y-5'" :style="isEmbedded ? undefined : 'background: var(--bg-canvas)'">
    <!-- Top bar when opened publicly (without login) -->
    <div v-if="!isEmbedded" class="surface-card p-4 flex flex-wrap items-center justify-between gap-3">
      <div class="flex items-center gap-3">
        <div class="w-9 h-9 rounded-lg flex items-center justify-center" style="background: var(--accent-soft); color: var(--accent)">
          <Download class="w-4 h-4" />
        </div>
        <div>
          <div class="font-semibold text-base">Server Master 客户端与服务端下载</div>
          <div class="text-xs" style="color: var(--text-secondary)">通过 GitHub Releases API 实时获取最新版本</div>
        </div>
      </div>
      <div class="flex items-center gap-2">
        <n-button size="small" secondary tag="a" :href="githubReleasesUrl" target="_blank">
          <template #icon><ExternalLink class="w-3.5 h-3.5" /></template>
          GitHub Releases
        </n-button>
        <n-button size="small" type="primary" @click="router.push('/login')">返回登录</n-button>
      </div>
    </div>

    <!-- Header & Controls -->
    <div class="surface-card p-5 flex flex-wrap items-center justify-between gap-4">
      <div class="space-y-1">
        <div class="flex flex-wrap items-center gap-2.5">
          <h1 class="text-lg font-semibold">版本发布中心</h1>
          <n-tag v-if="release?.tag_name" type="success" size="small" class="mono">
            {{ release.tag_name }}
          </n-tag>
          <n-tag v-else-if="notFound" type="warning" size="small">暂无正式 Release</n-tag>
          <n-tag size="small" class="mono">仓库: {{ githubRepo }}</n-tag>
          <n-tag v-if="sourceMode" size="small" type="info">{{ sourceMode }}</n-tag>
        </div>
        <p class="text-xs" style="color: var(--text-secondary)">
          支持 Android、HarmonyOS NEXT、Windows、macOS、Linux 客户端与多架构 Go 服务端单文件（不含 iOS）
        </p>
      </div>

      <div class="flex flex-wrap items-center gap-2">
        <n-button size="small" :loading="loading" @click="loadAll(true)">
          <template #icon><RefreshCw class="w-3.5 h-3.5" /></template>
          刷新最新版本
        </n-button>
        <n-button size="small" secondary tag="a" :href="release?.html_url || githubReleasesUrl" target="_blank">
          <template #icon><ExternalLink class="w-3.5 h-3.5" /></template>
          在 GitHub 查看
        </n-button>
        <n-button v-if="store.isAdmin" size="small" quaternary @click="openRepoModal">
          <template #icon><Settings class="w-3.5 h-3.5" /></template>
          配置仓库
        </n-button>
      </div>
    </div>

    <!-- Loading skeleton -->
    <div v-if="loading && !release" class="surface-card p-10 text-center text-sm" style="color: var(--text-secondary)">
      正在通过 GitHub Releases API 获取 {{ githubRepo }} 最新版本...
    </div>

    <!-- Error state -->
    <n-alert v-else-if="errorMsg" type="error" title="获取 GitHub Release 失败">
      <div class="space-y-2 text-xs">
        <div>{{ errorMsg }}</div>
        <div>
          可直接访问
          <a :href="githubReleasesUrl" target="_blank" class="underline font-medium">{{ githubReleasesUrl }}</a>
          手动下载安装包。
        </div>
      </div>
    </n-alert>

    <!-- Not found / No releases yet -->
    <div v-else-if="notFound" class="surface-card p-6 space-y-4">
      <n-alert type="info" title="尚未检测到已发布的 GitHub Release">
        当前仓库 <span class="mono font-medium">{{ githubRepo }}</span> 还没有公开发布带 <span class="mono">v*</span> 标签的 Release。
      </n-alert>
      <div class="text-xs space-y-2" style="color: var(--text-secondary)">
        <div>推送版本标签或手动触发 GitHub Actions 工作流后，系统会自动构建全平台安装包并在此页面展示：</div>
        <pre class="p-3 rounded border mono overflow-x-auto" style="border-color: var(--border-subtle); background: var(--bg-canvas)">git tag v1.0.0
git push origin v1.0.0</pre>
      </div>
      <div>
        <n-button size="small" type="primary" tag="a" :href="githubReleasesUrl" target="_blank">
          前往 GitHub Releases 页面
        </n-button>
      </div>
    </div>

    <template v-else-if="release">
      <!-- Recommended Current OS Banner -->
      <div v-if="recommendedAsset" class="surface-card p-5 flex flex-wrap items-center justify-between gap-4" style="border-color: var(--accent)">
        <div class="flex items-center gap-3.5">
          <div class="w-11 h-11 rounded-xl flex items-center justify-center" style="background: var(--accent-soft); color: var(--accent)">
            <Download class="w-5 h-5" />
          </div>
          <div>
            <div class="text-xs font-medium" style="color: var(--accent)">为当前设备推荐下载 · {{ recommendedAsset.platformLabel }}</div>
            <div class="font-semibold text-sm mt-0.5 mono">{{ recommendedAsset.asset.name }}</div>
            <div class="text-xs mt-0.5" style="color: var(--text-secondary)">
              大小 {{ formatBytes(recommendedAsset.asset.size) }} · 下载 {{ recommendedAsset.asset.download_count }} 次 · 发布于 {{ formatTime(release.published_at) }}
            </div>
          </div>
        </div>
        <div class="flex items-center gap-2">
          <n-button type="primary" tag="a" :href="recommendedAsset.asset.browser_download_url" target="_blank">
            <template #icon><Download class="w-4 h-4" /></template>
            立即下载
          </n-button>
          <n-button secondary @click="copyUrl(recommendedAsset.asset.browser_download_url)">复制链接</n-button>
        </div>
      </div>

      <!-- Client Apps Section -->
      <div class="surface-card p-5 space-y-4">
        <div class="flex items-center justify-between">
          <div>
            <h2 class="text-sm font-semibold">客户端安装包（全平台，不含 iOS）</h2>
            <p class="text-xs mt-0.5" style="color: var(--text-secondary)">连接任意 Server Master 服务端即可使用监控、SSH 终端、SFTP、AI Agent 与 MCP</p>
          </div>
          <span class="text-xs mono" style="color: var(--text-secondary)">{{ clientAssets.length }} 个文件</span>
        </div>

        <div class="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-3">
          <div
            v-for="item in clientAssets"
            :key="item.asset.name"
            class="p-4 rounded-lg border flex flex-col justify-between gap-3"
            style="border-color: var(--border-subtle)"
          >
            <div class="space-y-1.5">
              <div class="flex items-center justify-between gap-2">
                <div class="flex items-center gap-2 font-medium text-sm">
                  <component :is="item.icon" class="w-4 h-4" style="color: var(--accent)" />
                  <span>{{ item.platformLabel }}</span>
                </div>
                <n-tag size="tiny" :type="item.tagType">{{ item.badge }}</n-tag>
              </div>
              <div class="text-xs mono break-all" style="color: var(--text-secondary)">{{ item.asset.name }}</div>
              <div class="text-xs" style="color: var(--text-muted)">{{ item.hint }}</div>
            </div>

            <div class="flex items-center justify-between pt-2 border-t" style="border-color: var(--border-subtle)">
              <span class="text-xs mono" style="color: var(--text-secondary)">
                {{ formatBytes(item.asset.size) }} · {{ item.asset.download_count }} 次
              </span>
              <div class="flex items-center gap-1.5">
                <n-button size="tiny" quaternary @click="copyUrl(item.asset.browser_download_url)">复制</n-button>
                <n-button size="tiny" type="primary" tag="a" :href="item.asset.browser_download_url" target="_blank">下载</n-button>
              </div>
            </div>
          </div>
        </div>
      </div>

      <!-- Server Binaries Section -->
      <div class="surface-card p-5 space-y-4">
        <div class="flex items-center justify-between">
          <div>
            <h2 class="text-sm font-semibold">服务端程序（单二进制内嵌 Web 控制台）</h2>
            <p class="text-xs mt-0.5" style="color: var(--text-secondary)">下载解压后直接运行 <span class="mono">./server-master</span> 即可启动完整服务</p>
          </div>
          <span class="text-xs mono" style="color: var(--text-secondary)">{{ serverAssets.length }} 个文件</span>
        </div>

        <div class="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-3">
          <div
            v-for="item in serverAssets"
            :key="item.asset.name"
            class="p-4 rounded-lg border flex flex-col justify-between gap-3"
            style="border-color: var(--border-subtle)"
          >
            <div class="space-y-1.5">
              <div class="flex items-center justify-between gap-2">
                <div class="flex items-center gap-2 font-medium text-sm">
                  <Server class="w-4 h-4" style="color: var(--accent)" />
                  <span>{{ item.platformLabel }}</span>
                </div>
                <n-tag size="tiny" type="default" class="mono">{{ item.badge }}</n-tag>
              </div>
              <div class="text-xs mono break-all" style="color: var(--text-secondary)">{{ item.asset.name }}</div>
            </div>

            <div class="flex items-center justify-between pt-2 border-t" style="border-color: var(--border-subtle)">
              <span class="text-xs mono" style="color: var(--text-secondary)">
                {{ formatBytes(item.asset.size) }} · {{ item.asset.download_count }} 次
              </span>
              <div class="flex items-center gap-1.5">
                <n-button size="tiny" quaternary @click="copyUrl(item.asset.browser_download_url)">复制</n-button>
                <n-button size="tiny" secondary tag="a" :href="item.asset.browser_download_url" target="_blank">下载</n-button>
              </div>
            </div>
          </div>
        </div>
      </div>

      <!-- Other Assets & Release Notes -->
      <div v-if="otherAssets.length > 0" class="surface-card p-5 space-y-3">
        <h2 class="text-sm font-semibold">校验文件与其它产物</h2>
        <div class="space-y-2">
          <div
            v-for="asset in otherAssets"
            :key="asset.name"
            class="flex items-center justify-between p-2.5 rounded border text-xs"
            style="border-color: var(--border-subtle)"
          >
            <span class="mono">{{ asset.name }} ({{ formatBytes(asset.size) }})</span>
            <n-button size="tiny" secondary tag="a" :href="asset.browser_download_url" target="_blank">下载</n-button>
          </div>
        </div>
      </div>

      <div v-if="release.body" class="surface-card p-5 space-y-2">
        <div class="flex items-center justify-between">
          <h2 class="text-sm font-semibold">更新说明 (Release Notes)</h2>
          <span class="text-xs" style="color: var(--text-muted)">发布于 {{ formatTime(release.published_at) }}</span>
        </div>
        <pre class="text-xs whitespace-pre-wrap p-3 rounded border" style="border-color: var(--border-subtle); background: var(--bg-canvas); color: var(--text-secondary)">{{ release.body }}</pre>
      </div>
    </template>

    <!-- Admin GitHub Repo Config Modal -->
    <n-modal v-model:show="showRepoModal" preset="card" title="配置 GitHub Release 仓库" class="max-w-md">
      <n-form @submit.prevent="saveRepoConfig" class="space-y-3">
        <n-form-item label="GitHub 仓库 (owner/repo 或完整 URL)">
          <n-input v-model:value="repoInput" placeholder="imlinhanchao/svr" />
        </n-form-item>
        <div class="text-xs" style="color: var(--text-secondary)">
          页面将直接请求 GitHub API <span class="mono">/repos/{owner}/{repo}/releases/latest</span> 获取最新版本与下载地址。
        </div>
        <div class="flex justify-end gap-2">
          <n-button @click="showRepoModal = false">取消</n-button>
          <n-button type="primary" :loading="savingRepo" attr-type="submit">保存</n-button>
        </div>
      </n-form>
    </n-modal>
  </div>
</template>

<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { NAlert, NButton, NForm, NFormItem, NInput, NModal, NTag, useMessage } from 'naive-ui'
import {
  Download, ExternalLink, Laptop, Monitor, RefreshCw, Server, Settings, Smartphone
} from 'lucide-vue-next'
import { apiFetch, formatBytes } from '@/api/client'
import { useAppStore } from '@/stores/app'

interface ReleaseAsset {
  name: string
  size: number
  download_count: number
  browser_download_url: string
}

interface GitHubRelease {
  tag_name: string
  name: string
  body: string
  html_url: string
  published_at: string
  assets: ReleaseAsset[]
}

interface ClassifiedAsset {
  kind: 'client' | 'server' | 'other'
  osKey: string
  platformLabel: string
  badge: string
  tagType: 'default' | 'success' | 'info' | 'warning'
  hint: string
  icon: typeof Smartphone
  asset: ReleaseAsset
}

const store = useAppStore()
const router = useRouter()
const message = useMessage()

const isEmbedded = computed(() => Boolean(store.user))
const githubRepo = ref('imlinhanchao/svr')
const githubReleasesUrl = computed(() => `https://github.com/${githubRepo.value}/releases`)

const loading = ref(false)
const errorMsg = ref('')
const notFound = ref(false)
const sourceMode = ref('')
const release = ref<GitHubRelease | null>(null)

const showRepoModal = ref(false)
const repoInput = ref('')
const savingRepo = ref(false)

function classifyAsset(asset: ReleaseAsset): ClassifiedAsset {
  const n = asset.name.toLowerCase()
  if (n.includes('server-master-server-') || n.includes('-server-')) {
    let label = 'Server 服务端'
    let badge = 'Binary'
    if (n.includes('linux-amd64')) {
      label = 'Linux x86_64 服务端'
      badge = 'linux/amd64'
    } else if (n.includes('linux-arm64')) {
      label = 'Linux ARM64 服务端'
      badge = 'linux/arm64'
    } else if (n.includes('darwin-arm64')) {
      label = 'macOS Apple Silicon 服务端'
      badge = 'darwin/arm64'
    } else if (n.includes('darwin-amd64')) {
      label = 'macOS Intel 服务端'
      badge = 'darwin/amd64'
    } else if (n.includes('windows-amd64')) {
      label = 'Windows x64 服务端'
      badge = 'windows/amd64'
    }
    return {
      kind: 'server',
      osKey: 'server',
      platformLabel: label,
      badge,
      tagType: 'default',
      hint: '',
      icon: Server,
      asset
    }
  }

  if (n.endsWith('.apk') || n.includes('android')) {
    return {
      kind: 'client',
      osKey: 'android',
      platformLabel: 'Android 客户端',
      badge: 'APK',
      tagType: 'success',
      hint: 'Android 8.0+ 通用安装包',
      icon: Smartphone,
      asset
    }
  }
  if (n.endsWith('.hap') || n.includes('harmonyos')) {
    return {
      kind: 'client',
      osKey: 'harmonyos',
      platformLabel: 'HarmonyOS NEXT',
      badge: 'HAP 未签名',
      tagType: 'info',
      hint: '纯血鸿蒙安装包（未签名，需签名后安装或调试）',
      icon: Smartphone,
      asset
    }
  }
  if (n.includes('windows') || n.endsWith('.exe')) {
    return {
      kind: 'client',
      osKey: 'windows',
      platformLabel: 'Windows 桌面端',
      badge: 'Win x64',
      tagType: 'info',
      hint: '解压后运行 server_master_app.exe',
      icon: Monitor,
      asset
    }
  }
  if (n.includes('macos')) {
    return {
      kind: 'client',
      osKey: 'macos',
      platformLabel: 'macOS 桌面端',
      badge: 'macOS',
      tagType: 'default',
      hint: '解压后拖入“应用程序”运行',
      icon: Laptop,
      asset
    }
  }
  if (n.includes('linux')) {
    return {
      kind: 'client',
      osKey: 'linux',
      platformLabel: 'Linux 桌面端',
      badge: 'GTK x64',
      tagType: 'default',
      hint: '解压后运行 bundle 内的可执行文件',
      icon: Monitor,
      asset
    }
  }
  return {
    kind: 'other',
    osKey: 'other',
    platformLabel: asset.name,
    badge: 'Asset',
    tagType: 'default',
    hint: '',
    icon: Download,
    asset
  }
}

const classified = computed(() => (release.value?.assets || []).map(classifyAsset))
const clientAssets = computed(() => classified.value.filter((c) => c.kind === 'client'))
const serverAssets = computed(() => classified.value.filter((c) => c.kind === 'server'))
const otherAssets = computed(() => classified.value.filter((c) => c.kind === 'other').map((c) => c.asset))

const currentOsKey = computed(() => {
  const ua = navigator.userAgent.toLowerCase()
  if (ua.includes('harmonyos') || ua.includes('openharmony')) return 'harmonyos'
  if (ua.includes('android')) return 'android'
  if (ua.includes('windows')) return 'windows'
  if (ua.includes('macintosh') || ua.includes('mac os')) return 'macos'
  if (ua.includes('linux')) return 'linux'
  return ''
})

const recommendedAsset = computed(() => {
  if (!currentOsKey.value) return null
  return clientAssets.value.find((c) => c.osKey === currentOsKey.value) || null
})

function formatTime(iso?: string) {
  if (!iso) return '-'
  const d = new Date(iso)
  return Number.isNaN(d.getTime()) ? iso : d.toLocaleString()
}

async function copyUrl(url: string) {
  try {
    await navigator.clipboard.writeText(url)
    message.success('已复制下载链接')
  } catch {
    message.error('复制失败，请手动右键复制下载链接')
  }
}

function openRepoModal() {
  repoInput.value = githubRepo.value
  showRepoModal.value = true
}

async function saveRepoConfig() {
  savingRepo.value = true
  try {
    const res = await apiFetch<{ github_repo: string }>('/api/v1/releases/config', {
      method: 'PUT',
      body: JSON.stringify({ github_repo: repoInput.value })
    })
    githubRepo.value = res.github_repo
    showRepoModal.value = false
    message.success(`已切换仓库为 ${res.github_repo}`)
    await loadAll(true)
  } catch (e: unknown) {
    message.error(e instanceof Error ? e.message : '保存失败')
  } finally {
    savingRepo.value = false
  }
}

async function fetchFromGitHubDirect(): Promise<GitHubRelease | 'not_found'> {
  const url = `https://api.github.com/repos/${githubRepo.value}/releases/latest`
  const resp = await fetch(url, {
    headers: { Accept: 'application/vnd.github+json' }
  })
  if (resp.status === 404) return 'not_found'
  if (!resp.ok) {
    throw new Error(`GitHub API HTTP ${resp.status}`)
  }
  return (await resp.json()) as GitHubRelease
}

async function fetchFromServerProxy(forceRefresh: boolean): Promise<GitHubRelease | 'not_found'> {
  const query = forceRefresh ? '?refresh=1' : ''
  const resp = await fetch(`/api/v1/releases/latest${query}`)
  if (resp.status === 404) return 'not_found'
  if (!resp.ok) {
    const text = await resp.text()
    throw new Error(text || `Proxy HTTP ${resp.status}`)
  }
  return (await resp.json()) as GitHubRelease
}

async function loadAll(forceRefresh = false) {
  loading.value = true
  errorMsg.value = ''
  notFound.value = false
  sourceMode.value = ''
  try {
    try {
      const cfg = await apiFetch<{ github_repo?: string }>('/api/v1/releases/config')
      if (cfg?.github_repo) {
        githubRepo.value = cfg.github_repo
      }
    } catch {
      // keep default repo if config endpoint is unavailable
    }

    try {
      const direct = await fetchFromGitHubDirect()
      sourceMode.value = 'GitHub 直连'
      if (direct === 'not_found') {
        release.value = null
        notFound.value = true
      } else {
        release.value = direct
      }
      return
    } catch {
      // Fallback to server proxy when direct browser access fails or hits rate limits
      const proxied = await fetchFromServerProxy(forceRefresh)
      sourceMode.value = '服务端代理'
      if (proxied === 'not_found') {
        release.value = null
        notFound.value = true
      } else {
        release.value = proxied
      }
    }
  } catch (e: unknown) {
    errorMsg.value = e instanceof Error ? e.message : '加载版本信息失败'
  } finally {
    loading.value = false
  }
}

onMounted(() => {
  loadAll(false)
})
</script>
