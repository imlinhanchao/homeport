<template>
  <div class="ops-page">
    <div class="ops-page-header">
      <div>
        <h2 class="ops-page-title">系统设置、AI 渠道与 MCP 网关</h2>
        <p class="ops-page-subtitle">统一管理大模型渠道 (含 OpenCode / Cursor CLI)、MCP Token、两步验证 (TOTP)、成员权限与审计日志。</p>
      </div>
      <span class="ops-badge ops-badge-neutral mono">{{ store.user?.username }} · {{ store.user?.role }}</span>
    </div>

    <!-- Appearance / 3-state Theme Preference -->
    <div class="surface-card p-3.5 flex flex-wrap items-center justify-between gap-3">
      <div>
        <div class="text-sm font-semibold">外观主题</div>
        <div class="text-xs mt-0.5" style="color: var(--text-muted)">支持跟随系统自动切换深浅色，与桌面及移动端保持一致</div>
      </div>
      <div class="inline-flex items-center p-1 rounded-xl gap-1" style="background: var(--bg-elevated)">
        <button
          v-for="opt in themeOptions"
          :key="opt.value"
          type="button"
          class="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-medium transition-colors cursor-pointer"
          :style="
            store.themePreference === opt.value
              ? 'background: var(--brand-soft); color: var(--brand)'
              : 'color: var(--text-secondary)'
          "
          @click="store.setThemePreference(opt.value)"
        >
          <component :is="opt.icon" class="w-3.5 h-3.5" />
          <span>{{ opt.label }}</span>
        </button>
      </div>
    </div>

    <div class="surface-card p-4">
      <n-tabs type="line" animated>
        <!-- Tab 1: LLM Providers -->
        <n-tab-pane name="llm" tab="AI 模型渠道 (LLM Providers)">
          <div class="space-y-3 pt-2">
            <div class="flex flex-wrap items-center justify-between gap-2">
              <p class="text-sm" style="color: var(--text-secondary)">统一加密托管模型渠道，内置 Linux Agent 在 Web 与全平台 App 端共享使用。</p>
              <n-button v-if="store.isAdmin" type="primary" size="small" @click="openLLMModal()">
                <template #icon><Plus class="w-3.5 h-3.5" /></template>
                添加模型渠道
              </n-button>
            </div>
            <div class="border rounded-lg overflow-hidden" style="border-color: var(--border-subtle)">
              <n-data-table :columns="llmCols" :data="providers" :bordered="false" :scroll-x="700" />
            </div>
          </div>
        </n-tab-pane>

        <!-- Tab 2: MCP Server & Tokens -->
        <n-tab-pane v-if="store.isAdmin" name="mcp" tab="MCP 服务与 Token 管理">
          <div class="space-y-4 pt-2">
            <div class="surface-elevated p-4 flex flex-wrap items-center justify-between gap-3">
              <div>
                <div class="text-sm font-semibold">原生 MCP Server 端点已就绪</div>
                <div class="text-xs mono mt-1" style="color: var(--text-secondary)">
                  Streamable HTTP: {{ originUrl }}/mcp · Legacy SSE: {{ originUrl }}/mcp/sse · CLI 桥接: server-master mcp-stdio
                </div>
              </div>
              <n-button type="primary" size="small" @click="openMCPModal()">生成 MCP Token</n-button>
            </div>

            <div v-if="createdTokenBundle" class="surface-elevated p-4 space-y-3" style="border: 1px solid var(--brand-border)">
              <div class="flex items-center justify-between">
                <span class="text-sm font-semibold" style="color: var(--brand)">新 MCP Token 已生成 (明文仅展示一次，请立即保存)</span>
                <n-button size="small" @click="createdTokenBundle = null">收起</n-button>
              </div>
              <div class="ops-code-block break-all">
                {{ createdTokenBundle.plain_token }}
              </div>
              <div class="grid grid-cols-1 lg:grid-cols-2 gap-3">
                <div class="space-y-1.5">
                  <div class="flex justify-between text-xs font-medium">
                    <span>Streamable HTTP 配置 (Cursor / Claude / Antigravity)</span>
                    <n-button size="tiny" secondary @click="copyText(JSON.stringify(createdTokenBundle.http_config, null, 2))">复制 JSON</n-button>
                  </div>
                  <pre class="ops-code-block">{{ JSON.stringify(createdTokenBundle.http_config, null, 2) }}</pre>
                </div>
                <div class="space-y-1.5">
                  <div class="flex justify-between text-xs font-medium">
                    <span>本地 CLI Stdio 桥接配置</span>
                    <n-button size="tiny" secondary @click="copyText(JSON.stringify(createdTokenBundle.stdio_config, null, 2))">复制 JSON</n-button>
                  </div>
                  <pre class="ops-code-block">{{ JSON.stringify(createdTokenBundle.stdio_config, null, 2) }}</pre>
                </div>
              </div>
            </div>

            <div class="border rounded-lg overflow-hidden" style="border-color: var(--border-subtle)">
              <n-data-table :columns="mcpCols" :data="mcpTokens" :bordered="false" :scroll-x="700" />
            </div>
          </div>
        </n-tab-pane>

        <!-- Tab 3: Users & Security (2FA / Sessions) -->
        <n-tab-pane name="security" tab="账号与两步验证 (2FA)">
          <div class="space-y-5 pt-2">
            <!-- Personal TOTP -->
            <div class="surface-elevated p-4 space-y-3">
              <div class="flex flex-wrap items-center justify-between gap-2">
                <div>
                  <div class="text-sm font-semibold">个人两步验证 (TOTP)</div>
                  <div class="text-sm mt-0.5" style="color: var(--text-secondary)">
                    当前状态:
                    <span class="ops-badge ml-1" :class="store.user?.totp_enabled ? 'ops-badge-ok' : 'ops-badge-neutral'">
                      {{ store.user?.totp_enabled ? '已开启保护' : '未开启' }}
                    </span>
                  </div>
                </div>
                <div class="flex gap-2">
                  <n-button v-if="!store.user?.totp_enabled" size="small" type="primary" @click="startTOTPSetup">绑定验证器</n-button>
                  <n-button v-else size="small" type="error" secondary @click="disableTOTP">关闭 2FA</n-button>
                </div>
              </div>
              <div v-if="totpSetupInfo" class="p-3.5 rounded-lg border space-y-2 text-sm" style="background: var(--bg-surface); border-color: var(--border-subtle)">
                <div>请在 Google Authenticator / 1Password 中添加密钥：<span class="mono font-semibold">{{ totpSetupInfo.secret }}</span></div>
                <div class="mono text-xs break-all" style="color: var(--text-muted)">{{ totpSetupInfo.otpauth_uri }}</div>
                <div class="flex items-center gap-2 pt-1">
                  <n-input v-model:value="totpVerifyCode" size="small" placeholder="输入 6 位验证码" style="width: 180px" class="mono" />
                  <n-button size="small" type="primary" @click="confirmEnableTOTP">验证并启用</n-button>
                </div>
              </div>
            </div>

            <!-- Active Sessions -->
            <div class="space-y-2.5">
              <div class="text-sm font-semibold">活跃登录设备会话</div>
              <div class="border rounded-lg overflow-hidden" style="border-color: var(--border-subtle)">
                <n-data-table :columns="sessionCols" :data="sessions" :bordered="false" :scroll-x="660" />
              </div>
            </div>

            <!-- User Management (Admin) -->
            <div v-if="store.isAdmin" class="space-y-2.5">
              <div class="flex items-center justify-between">
                <div class="text-sm font-semibold">用户与角色权限 (admin / operator / viewer)</div>
                <n-button size="small" type="primary" @click="showUserModal = true">新增成员</n-button>
              </div>
              <div class="border rounded-lg overflow-hidden" style="border-color: var(--border-subtle)">
                <n-data-table :columns="userCols" :data="users" :bordered="false" :scroll-x="560" />
              </div>
            </div>
          </div>
        </n-tab-pane>

        <!-- Tab 4: Unified Audit Logs -->
        <n-tab-pane v-if="store.canOperate" name="audit" tab="全链路操作审计日志">
          <div class="space-y-3 pt-2">
            <div class="flex items-center gap-3">
              <n-select
                v-model:value="auditSource"
                clearable
                size="small"
                placeholder="全部来源"
                style="width: 200px"
                :options="[
                  { label: 'Web Shell', value: 'web_shell' },
                  { label: 'SFTP', value: 'sftp' },
                  { label: '内置 Linux Agent', value: 'builtin_agent' },
                  { label: '外部 MCP 调用', value: 'mcp' }
                ]"
                @update:value="loadAudit"
              />
              <n-button size="small" secondary @click="loadAudit">刷新</n-button>
            </div>
            <div class="border rounded-lg overflow-hidden" style="border-color: var(--border-subtle)">
              <n-data-table :columns="auditCols" :data="auditLogs" :bordered="false" :scroll-x="780" />
            </div>
          </div>
        </n-tab-pane>
      </n-tabs>
    </div>

    <!-- LLM Modal -->
    <n-modal v-model:show="showLLMModal" preset="card" :title="editingLLMId ? '编辑模型渠道' : '添加模型渠道'" style="max-width: 560px">
      <n-form class="space-y-3">
        <n-form-item label="渠道名称">
          <n-input v-model:value="llmForm.name" placeholder="DeepSeek / OpenAI / Claude / Gemini" />
        </n-form-item>
        <div class="grid grid-cols-1 sm:grid-cols-2 gap-3">
          <n-form-item label="协议类型">
            <n-select
              v-model:value="llmForm.provider_type"
              :options="[
                { label: 'OpenAI 兼容 (DeepSeek/Ollama/通义等)', value: 'openai_compatible' },
                { label: 'Anthropic Claude 原生', value: 'anthropic' },
                { label: 'Google Gemini 原生', value: 'gemini' },
                { label: 'OpenCode (本机 CLI / Serve / Zen API)', value: 'opencode' },
                { label: 'Cursor (本机 Agent CLI / API Key)', value: 'cursor' }
              ]"
              @update:value="onProviderTypeChange"
            />
          </n-form-item>
          <n-form-item label="默认模型 ID">
            <n-input
              v-model:value="llmForm.default_model"
              :placeholder="isCLIProvider ? '留空或填 default 使用本机默认模型' : 'deepseek-chat / gpt-4o / gemini-2.5-flash'"
              class="mono"
            />
          </n-form-item>
        </div>
        <div v-if="isCLIProvider" class="surface-elevated p-3 text-sm space-y-1.5">
          <div class="flex items-center justify-between gap-2">
            <span :style="{ color: cliInfo?.installed ? 'var(--ok)' : 'var(--warn)' }">
              {{ cliInfoLoading ? '正在探测服务端本机 CLI...' : cliInfo?.installed ? `已检测到本机 CLI: ${cliInfo.binary_path}` : (cliInfo?.message || '未检测到本机 CLI，也可填写远端/Zen URL + Key') }}
            </span>
            <n-button size="tiny" secondary :loading="cliInfoLoading" @click="probeCLI(llmForm.provider_type, true)">探测并填充模型</n-button>
          </div>
          <div class="text-xs" style="color: var(--text-muted)">
            <template v-if="llmForm.provider_type === 'opencode'">
              Base URL 与 API Key 均可选：留空直接复用本机 `opencode`；也可填 `http://127.0.0.1:4096`（attach）或 `https://opencode.ai/zen/v1`（Zen API）。
            </template>
            <template v-else>
              Base URL 与 API Key 均可选：留空直接复用服务端本机已登录 `cursor-agent` 账号，或填写 `CURSOR_API_KEY` 与自定义 Endpoint。
            </template>
          </div>
        </div>
        <n-form-item :label="isCLIProvider ? 'Base URL / CLI 路径 (可选)' : 'Base URL'">
          <n-input
            v-model:value="llmForm.base_url"
            :placeholder="llmForm.provider_type === 'opencode' ? '留空用本机 CLI；或 http://127.0.0.1:4096 / https://opencode.ai/zen/v1' : llmForm.provider_type === 'cursor' ? '留空用本机 CLI；或 https://api2.cursor.sh' : 'https://api.openai.com/v1'"
            class="mono"
          />
        </n-form-item>
        <n-form-item :label="editingLLMId ? 'API Key (留空不修改)' : (isCLIProvider ? 'API Key (复用本机登录可留空)' : 'API Key')">
          <n-input v-model:value="llmForm.api_key" type="password" show-password-on="click" :placeholder="isCLIProvider ? '可选' : 'sk-...'" />
        </n-form-item>
        <n-form-item label="可选模型列表 (逗号分隔)">
          <n-input v-model:value="llmForm.modelsText" placeholder="deepseek-chat, deepseek-reasoner" class="mono" />
        </n-form-item>
        <div class="ops-switch-card">
          <div>
            <div class="text-sm font-medium">设为默认 AI 模型渠道</div>
            <div class="text-xs" style="color: var(--text-muted)">新建 Agent 对话时默认优先选用此模型</div>
          </div>
          <n-switch v-model:value="llmForm.is_default">
            <template #checked>默认</template>
            <template #unchecked>普通</template>
          </n-switch>
        </div>
      </n-form>
      <template #footer>
        <div class="flex justify-end gap-2">
          <n-button @click="showLLMModal = false">取消</n-button>
          <n-button type="primary" @click="saveLLM">保存</n-button>
        </div>
      </template>
    </n-modal>

    <!-- MCP Token Modal -->
    <n-modal v-model:show="showMCPModal" preset="card" title="创建 MCP Token" style="max-width: 520px">
      <n-form class="space-y-3">
        <n-form-item label="Token 名称">
          <n-input v-model:value="mcpForm.name" placeholder="例如：Cursor 本机开发" />
        </n-form-item>
        <n-form-item label="权限档位">
          <n-select
            v-model:value="mcpForm.permission_level"
            :options="[
              { label: 'metrics_readonly (仅查指标与告警)', value: 'metrics_readonly' },
              { label: 'diag_readonly (额外允许只读诊断命令与读文件)', value: 'diag_readonly' },
              { label: 'ops_readwrite (全功能读写执行，保留高危黑名单)', value: 'ops_readwrite' }
            ]"
          />
        </n-form-item>
        <div class="ops-switch-card">
          <div>
            <div class="text-sm font-medium">允许访问全部纳管服务器</div>
            <div class="text-xs" style="color: var(--text-muted)">关闭后仅可操作下方勾选的白名单主机</div>
          </div>
          <n-switch v-model:value="mcpForm.allow_all_servers">
            <template #checked>全部主机</template>
            <template #unchecked>仅白名单</template>
          </n-switch>
        </div>
        <n-form-item v-if="!mcpForm.allow_all_servers" label="允许访问的服务器白名单">
          <n-select
            v-model:value="mcpForm.allowed_server_ids"
            multiple
            :options="store.servers.map((s) => ({ label: `${s.name} (${s.host})`, value: s.id }))"
          />
        </n-form-item>
      </n-form>
      <template #footer>
        <div class="flex justify-end gap-2">
          <n-button @click="showMCPModal = false">取消</n-button>
          <n-button type="primary" @click="createMCPToken">生成</n-button>
        </div>
      </template>
    </n-modal>

    <!-- Add User Modal -->
    <n-modal v-model:show="showUserModal" preset="card" title="新增成员" style="max-width: 440px">
      <n-form class="space-y-3">
        <n-form-item label="用户名">
          <n-input v-model:value="userForm.username" />
        </n-form-item>
        <n-form-item label="初始密码 (>=6位)">
          <n-input v-model:value="userForm.password" type="password" show-password-on="click" />
        </n-form-item>
        <n-form-item label="角色">
          <n-select
            v-model:value="userForm.role"
            :options="[
              { label: 'admin (超级管理员)', value: 'admin' },
              { label: 'operator (运维人员)', value: 'operator' },
              { label: 'viewer (只读观察者)', value: 'viewer' }
            ]"
          />
        </n-form-item>
      </n-form>
      <template #footer>
        <div class="flex justify-end gap-2">
          <n-button @click="showUserModal = false">取消</n-button>
          <n-button type="primary" @click="createUser">创建</n-button>
        </div>
      </template>
    </n-modal>
  </div>
</template>

<script setup lang="ts">
import { computed, h, onMounted, reactive, ref } from 'vue'
import { NButton, NDataTable, NForm, NFormItem, NInput, NModal, NSelect, NSwitch, NTabs, NTabPane, useMessage } from 'naive-ui'
import { Monitor, Moon, Plus, Sun } from 'lucide-vue-next'
import { apiFetch } from '@/api/client'
import { type ThemePreference, useAppStore } from '@/stores/app'

const store = useAppStore()
const message = useMessage()
const originUrl = location.origin

const themeOptions: { value: ThemePreference; label: string; icon: any }[] = [
  { value: 'system', label: '跟随系统', icon: Monitor },
  { value: 'dark', label: '深色', icon: Moon },
  { value: 'light', label: '浅色', icon: Sun }
]

const providers = ref<any[]>([])
const mcpTokens = ref<any[]>([])
const sessions = ref<any[]>([])
const users = ref<any[]>([])
const auditLogs = ref<any[]>([])
const auditSource = ref<string | null>(null)

const showLLMModal = ref(false)
const editingLLMId = ref('')
const cliInfo = ref<{ installed: boolean; binary_path?: string; default_model?: string; models?: string[]; message?: string } | null>(null)
const cliInfoLoading = ref(false)
const llmForm = reactive({
  name: '',
  provider_type: 'openai_compatible',
  base_url: 'https://api.openai.com/v1',
  api_key: '',
  default_model: 'gpt-4o-mini',
  modelsText: 'gpt-4o-mini, gpt-4o',
  is_default: true
})
const isCLIProvider = computed(() => llmForm.provider_type === 'opencode' || llmForm.provider_type === 'cursor')

async function probeCLI(kind: string, applyModels = false) {
  if (kind !== 'opencode' && kind !== 'cursor') {
    cliInfo.value = null
    return
  }
  cliInfoLoading.value = true
  try {
    const info = await apiFetch<any>(`/api/v1/llm-providers/cli-info?type=${kind}`)
    cliInfo.value = info
    if (applyModels && info.installed) {
      if (info.default_model) llmForm.default_model = info.default_model
      if (Array.isArray(info.models) && info.models.length > 0) {
        llmForm.modelsText = info.models.slice(0, 12).join(', ')
      }
      if (!llmForm.name.trim()) {
        llmForm.name = kind === 'opencode' ? 'OpenCode CLI' : 'Cursor Agent'
      }
    }
  } catch (e: any) {
    cliInfo.value = { installed: false, message: e.message }
  } finally {
    cliInfoLoading.value = false
  }
}

function onProviderTypeChange(val: string) {
  if (val === 'opencode') {
    if (llmForm.base_url === 'https://api.openai.com/v1') llmForm.base_url = ''
    if (!editingLLMId.value) {
      if (!llmForm.name) llmForm.name = 'OpenCode CLI'
      llmForm.default_model = 'default'
      llmForm.modelsText = 'default'
    }
    probeCLI('opencode', !editingLLMId.value)
  } else if (val === 'cursor') {
    if (llmForm.base_url === 'https://api.openai.com/v1') llmForm.base_url = ''
    if (!editingLLMId.value) {
      if (!llmForm.name) llmForm.name = 'Cursor Agent'
      llmForm.default_model = 'default'
      llmForm.modelsText = 'default'
    }
    probeCLI('cursor', !editingLLMId.value)
  } else {
    cliInfo.value = null
    if (!llmForm.base_url && val === 'openai_compatible') {
      llmForm.base_url = 'https://api.openai.com/v1'
    }
  }
}

const showMCPModal = ref(false)
const createdTokenBundle = ref<any>(null)
const mcpForm = reactive({
  name: '',
  permission_level: 'diag_readonly',
  allow_all_servers: true,
  allowed_server_ids: [] as string[]
})

const totpSetupInfo = ref<{ secret: string; otpauth_uri: string } | null>(null)
const totpVerifyCode = ref('')
const showUserModal = ref(false)
const userForm = reactive({ username: '', password: '', role: 'operator' })

async function loadAll() {
  if (store.canOperate) {
    providers.value = await apiFetch('/api/v1/llm-providers')
    await loadAudit()
  }
  sessions.value = await apiFetch('/api/v1/auth/sessions')
  if (store.isAdmin) {
    mcpTokens.value = await apiFetch('/api/v1/mcp-tokens')
    users.value = await apiFetch('/api/v1/users')
  }
}

async function loadAudit() {
  const qs = auditSource.value ? `?source=${auditSource.value}&limit=100` : '?limit=100'
  auditLogs.value = await apiFetch(`/api/v1/audit-logs${qs}`)
}

function openLLMModal(p?: any) {
  editingLLMId.value = p?.id || ''
  llmForm.name = p?.name || ''
  llmForm.provider_type = p?.provider_type || 'openai_compatible'
  llmForm.base_url = p ? (p.base_url || '') : 'https://api.openai.com/v1'
  llmForm.api_key = ''
  llmForm.default_model = p?.default_model || 'gpt-4o-mini'
  llmForm.modelsText = (p?.models || [llmForm.default_model]).join(', ')
  llmForm.is_default = p ? p.is_default : providers.value.length === 0
  cliInfo.value = null
  if (llmForm.provider_type === 'opencode' || llmForm.provider_type === 'cursor') {
    probeCLI(llmForm.provider_type, false)
  }
  showLLMModal.value = true
}

async function saveLLM() {
  const models = llmForm.modelsText.split(',').map((s) => s.trim()).filter(Boolean)
  const payload: any = {
    name: llmForm.name,
    provider_type: llmForm.provider_type,
    base_url: llmForm.base_url,
    default_model: llmForm.default_model,
    models: models.length ? models : [llmForm.default_model],
    is_default: llmForm.is_default
  }
  if (llmForm.api_key) payload.api_key = llmForm.api_key
  if (editingLLMId.value) {
    await apiFetch(`/api/v1/llm-providers/${editingLLMId.value}`, { method: 'PUT', body: JSON.stringify(payload) })
  } else {
    await apiFetch('/api/v1/llm-providers', { method: 'POST', body: JSON.stringify(payload) })
  }
  showLLMModal.value = false
  await loadAll()
  message.success('模型渠道已保存')
}

async function testLLM(id: string) {
  const res = await apiFetch<{ ok: boolean; reply?: string; error?: string }>(`/api/v1/llm-providers/${id}/test`, { method: 'POST' })
  if (res.ok) message.success(`连通成功: ${res.reply}`)
  else message.error(`测试失败: ${res.error}`)
}

async function deleteLLM(id: string) {
  await apiFetch(`/api/v1/llm-providers/${id}`, { method: 'DELETE' })
  await loadAll()
}

function openMCPModal() {
  mcpForm.name = ''
  mcpForm.permission_level = 'diag_readonly'
  mcpForm.allow_all_servers = true
  mcpForm.allowed_server_ids = []
  showMCPModal.value = true
}

async function createMCPToken() {
  const res = await apiFetch('/api/v1/mcp-tokens', { method: 'POST', body: JSON.stringify(mcpForm) })
  createdTokenBundle.value = res
  showMCPModal.value = false
  await loadAll()
  message.success('MCP Token 创建成功')
}

async function revokeMCP(id: string) {
  await apiFetch(`/api/v1/mcp-tokens/${id}`, { method: 'DELETE' })
  await loadAll()
}

async function startTOTPSetup() {
  totpSetupInfo.value = await apiFetch('/api/v1/auth/totp/setup', { method: 'POST' })
}

async function confirmEnableTOTP() {
  try {
    await apiFetch('/api/v1/auth/totp/enable', { method: 'POST', body: JSON.stringify({ code: totpVerifyCode.value }) })
    totpSetupInfo.value = null
    totpVerifyCode.value = ''
    await store.loadMe()
    message.success('2FA 已启用')
  } catch (e: any) {
    message.error(e.message)
  }
}

async function disableTOTP() {
  await apiFetch('/api/v1/auth/totp/disable', { method: 'POST' })
  await store.loadMe()
  message.success('2FA 已关闭')
}

async function revokeSession(id: string) {
  await apiFetch(`/api/v1/auth/sessions/${id}`, { method: 'DELETE' })
  await loadAll()
}

async function createUser() {
  try {
    await apiFetch('/api/v1/users', { method: 'POST', body: JSON.stringify(userForm) })
    showUserModal.value = false
    userForm.username = ''
    userForm.password = ''
    await loadAll()
    message.success('成员已创建')
  } catch (e: any) {
    message.error(e.message)
  }
}

async function deleteUser(id: string) {
  await apiFetch(`/api/v1/users/${id}`, { method: 'DELETE' })
  await loadAll()
}

async function copyText(t: string) {
  await navigator.clipboard.writeText(t)
  message.success('已复制到剪贴板')
}

const llmCols = [
  { title: '名称', key: 'name' },
  { title: '协议', key: 'provider_type', render: (r: any) => h('span', { class: 'ops-badge ops-badge-info mono' }, r.provider_type) },
  { title: '默认模型', key: 'default_model', render: (r: any) => h('span', { class: 'mono' }, r.default_model) },
  {
    title: '状态',
    key: 'is_default',
    render: (r: any) => (r.is_default ? h('span', { class: 'ops-badge ops-badge-ok' }, '默认渠道') : h('span', { class: 'ops-badge ops-badge-neutral' }, '普通'))
  },
  {
    title: '操作',
    key: 'actions',
    render: (r: any) =>
      store.isAdmin
        ? h('div', { class: 'flex gap-2' }, [
            h(NButton, { size: 'small', onClick: () => testLLM(r.id) }, () => '连通测试'),
            h(NButton, { size: 'small', onClick: () => openLLMModal(r) }, () => '编辑'),
            h(NButton, { size: 'small', type: 'error', secondary: true, onClick: () => deleteLLM(r.id) }, () => '删除')
          ])
        : '-'
  }
]

const mcpCols = [
  { title: '名称', key: 'name' },
  { title: '前缀', key: 'token_prefix', render: (r: any) => h('span', { class: 'mono' }, r.token_prefix + '...') },
  { title: '权限档位', key: 'permission_level', render: (r: any) => h('span', { class: 'ops-badge ops-badge-info mono' }, r.permission_level) },
  { title: '主机范围', key: 'allow_all_servers', render: (r: any) => (r.allow_all_servers ? '全部主机' : `${r.allowed_server_ids?.length || 0} 台白名单`) },
  {
    title: '操作',
    key: 'actions',
    render: (r: any) => h(NButton, { size: 'small', type: 'error', secondary: true, onClick: () => revokeMCP(r.id) }, () => '吊销')
  }
]

const sessionCols = [
  { title: 'IP', key: 'ip_addr', render: (r: any) => h('span', { class: 'mono text-xs' }, r.ip_addr) },
  { title: '设备 UA', key: 'user_agent', ellipsis: { tooltip: true } },
  { title: '最近活跃', key: 'last_used_at', render: (r: any) => h('span', { class: 'mono text-xs' }, new Date(r.last_used_at * 1000).toLocaleString()) },
  { title: '操作', key: 'act', render: (r: any) => h(NButton, { size: 'small', type: 'error', secondary: true, onClick: () => revokeSession(r.id) }, () => '下线') }
]

const userCols = [
  { title: '用户名', key: 'username' },
  { title: '角色', key: 'role', render: (r: any) => h('span', { class: 'ops-badge ops-badge-neutral mono' }, r.role) },
  { title: '2FA', key: 'totp_enabled', render: (r: any) => (r.totp_enabled ? '已开启' : '未开启') },
  {
    title: '操作',
    key: 'act',
    render: (r: any) =>
      r.id === store.user?.id ? '-' : h(NButton, { size: 'small', type: 'error', secondary: true, onClick: () => deleteUser(r.id) }, () => '删除')
  }
]

const auditCols = [
  { title: '时间', key: 'ts', render: (r: any) => h('span', { class: 'mono text-xs' }, new Date(r.ts * 1000).toLocaleString()) },
  { title: '来源', key: 'source', render: (r: any) => h('span', { class: 'ops-badge ops-badge-neutral mono' }, r.source) },
  { title: '操作者', key: 'actor_name' },
  { title: '动作', key: 'action' },
  { title: '命令/路径', key: 'command', render: (r: any) => h('span', { class: 'mono text-xs' }, r.command || '-') },
  { title: '状态', key: 'status', render: (r: any) => h('span', { class: `ops-badge ${r.status === 'success' || r.status === 'ok' ? 'ops-badge-ok' : 'ops-badge-neutral'}` }, r.status) }
]

onMounted(loadAll)
</script>
