<template>
  <div class="min-h-screen flex items-center justify-center p-6" style="background: var(--bg-canvas)">
    <div class="surface-card w-full max-w-md p-7 space-y-5">
      <div class="flex items-center gap-3">
        <div class="w-10 h-10 rounded-xl flex items-center justify-center" style="background: var(--accent-soft); color: var(--accent)">
          <TerminalSquare class="w-5 h-5" />
        </div>
        <div>
          <h1 class="text-lg font-semibold">登录 Server Master</h1>
          <p class="text-xs" style="color: var(--text-secondary)">服务器监控 · Shell · SFTP · MCP · Linux AI Agent</p>
        </div>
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
            <n-input v-model:value="totpCode" placeholder="000000" maxlength="6" />
          </n-form-item>
        </template>
        <n-button type="primary" block :loading="loading" attr-type="submit">
          {{ mfaTicket ? '验证并登录' : '登录' }}
        </n-button>
      </n-form>

      <div class="pt-3 border-t flex items-center justify-between text-xs" style="border-color: var(--border-subtle); color: var(--text-secondary)">
        <span>需要桌面或移动端客户端？</span>
        <n-button text type="primary" size="small" @click="router.push('/downloads')">
          下载各平台最新版本
        </n-button>
      </div>
    </div>
  </div>
</template>

<script setup lang="ts">
import { ref } from 'vue'
import { useRouter } from 'vue-router'
import { NAlert, NButton, NForm, NFormItem, NInput, useMessage } from 'naive-ui'
import { TerminalSquare } from 'lucide-vue-next'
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
    message.error(e.message)
  } finally {
    loading.value = false
  }
}
</script>
