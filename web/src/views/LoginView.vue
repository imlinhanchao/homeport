<template>
  <div class="min-h-screen flex items-center justify-center p-6 relative" style="background: var(--bg-canvas)">
    <div class="absolute top-5 right-5 flex items-center gap-2">
      <n-button size="small" secondary @click="router.push('/downloads')">
        <template #icon><Download class="w-4 h-4" /></template>
        客户端下载
      </n-button>
      <n-button quaternary size="small" @click="store.toggleTheme()" aria-label="切换主题">
        <template #icon>
          <Sun v-if="store.darkMode" class="w-4 h-4" />
          <Moon v-else class="w-4 h-4" />
        </template>
      </n-button>
    </div>

    <div class="surface-card w-full max-w-md p-7 space-y-6">
      <div class="flex items-center gap-3.5">
        <div
          class="w-11 h-11 rounded-xl flex items-center justify-center p-2 shrink-0"
          style="background: #0A1B2A"
        >
          <img src="/homeport-mark-dark.svg" alt="Homeport" class="w-full h-full object-contain" />
        </div>
        <div>
          <h1 class="text-xl font-semibold">登录 Homeport</h1>
          <p class="text-sm mt-0.5" style="color: var(--text-secondary)">统一运维控制中心</p>
        </div>
      </div>

      <div class="flex flex-wrap gap-1.5">
        <span class="ops-badge ops-badge-info">SSH 无侵入监控</span>
        <span class="ops-badge ops-badge-neutral">持久化终端 &amp; SFTP</span>
        <span class="ops-badge ops-badge-neutral">AI Agent &amp; MCP</span>
      </div>

      <n-form @submit.prevent="submit" class="space-y-4">
        <template v-if="!mfaTicket">
          <n-form-item label="用户名">
            <n-input v-model:value="username" placeholder="请输入用户名" />
          </n-form-item>
          <n-form-item label="密码">
            <n-input v-model:value="password" type="password" show-password-on="click" placeholder="请输入密码" />
          </n-form-item>
        </template>
        <template v-else>
          <n-alert type="info" title="需要两步验证 (TOTP)">请输入验证器 App 中的 6 位动态口令</n-alert>
          <n-form-item label="TOTP 验证码">
            <n-input v-model:value="totpCode" placeholder="000000" maxlength="6" class="mono" />
          </n-form-item>
        </template>
        <n-button type="primary" block size="large" :loading="loading" attr-type="submit">
          {{ mfaTicket ? '验证并登录' : '登录控制台' }}
        </n-button>
      </n-form>

      <div
        class="pt-4 border-t flex items-center justify-between text-sm"
        style="border-color: var(--border-subtle); color: var(--text-secondary)"
      >
        <span>需要桌面或移动端客户端？</span>
        <n-button text type="primary" @click="router.push('/downloads')">
          查看 Release 下载
        </n-button>
      </div>
    </div>
  </div>
</template>

<script setup lang="ts">
import { ref } from 'vue'
import { useRouter } from 'vue-router'
import { NAlert, NButton, NForm, NFormItem, NInput, useMessage } from 'naive-ui'
import { Download, Moon, Sun } from 'lucide-vue-next'
import { apiFetch } from '@/api/client'
import { useAppStore } from '@/stores/app'

const router = useRouter()
const store = useAppStore()
const message = useMessage()

const username = ref('')
const password = ref('')
const totpCode = ref('')
const mfaTicket = ref('')
const loading = ref(false)

async function submit() {
  loading.value = true
  try {
    const payload = mfaTicket.value
      ? { mfa_ticket: mfaTicket.value, totp_code: totpCode.value }
      : { username: username.value, password: password.value }
    const res = await apiFetch('/api/v1/auth/login', {
      method: 'POST',
      body: JSON.stringify(payload)
    })
    if (res.mfa_required) {
      mfaTicket.value = res.mfa_ticket
      return
    }
    await store.completeAuth(res.access_token, res.refresh_token, res.user)
    router.push('/dashboard')
  } catch (e: any) {
    message.error(e.message || '登录失败')
  } finally {
    loading.value = false
  }
}
</script>
