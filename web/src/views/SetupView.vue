<template>
  <div class="min-h-screen flex items-center justify-center p-6 relative" style="background: var(--bg-canvas)">
    <div class="absolute top-5 right-5">
      <n-button quaternary size="small" @click="store.toggleTheme()" aria-label="切换主题">
        <template #icon>
          <Sun v-if="store.darkMode" class="w-4 h-4" />
          <Moon v-else class="w-4 h-4" />
        </template>
      </n-button>
    </div>

    <div class="w-full max-w-[400px] space-y-8">
      <div class="flex items-center gap-3.5">
        <div
          class="w-12 h-12 rounded-2xl flex items-center justify-center p-2.5 shrink-0"
          style="background: #0A1B2A"
        >
          <img src="/homeport-mark-dark.svg" alt="Homeport" class="w-full h-full object-contain" />
        </div>
        <div>
          <h1 class="text-2xl font-bold tracking-tight">初始化 Homeport</h1>
          <p class="text-sm mt-0.5" style="color: var(--text-secondary)">创建首个超级管理员账号以启用控制台</p>
        </div>
      </div>

      <n-form @submit.prevent="submit" class="space-y-4">
        <n-form-item label="管理员用户名">
          <n-input v-model:value="username" size="large" placeholder="admin" />
        </n-form-item>
        <n-form-item label="密码 (至少 6 位)">
          <n-input v-model:value="password" size="large" type="password" show-password-on="click" placeholder="设置强密码" />
        </n-form-item>
        <n-form-item label="确认密码">
          <n-input v-model:value="confirm" size="large" type="password" show-password-on="click" placeholder="再次输入密码" />
        </n-form-item>
        <n-button type="primary" block size="large" style="height: 48px" :loading="loading" attr-type="submit">
          完成初始化并进入控制台
        </n-button>
      </n-form>
    </div>
  </div>
</template>

<script setup lang="ts">
import { ref } from 'vue'
import { useRouter } from 'vue-router'
import { NButton, NForm, NFormItem, NInput, useMessage } from 'naive-ui'
import { Moon, Sun } from 'lucide-vue-next'
import { apiFetch } from '@/api/client'
import { useAppStore } from '@/stores/app'

const router = useRouter()
const store = useAppStore()
const message = useMessage()

const username = ref('admin')
const password = ref('')
const confirm = ref('')
const loading = ref(false)

async function submit() {
  if (password.value !== confirm.value) {
    message.error('两次输入的密码不一致')
    return
  }
  loading.value = true
  try {
    const res = await apiFetch('/api/v1/setup/init', {
      method: 'POST',
      body: JSON.stringify({ username: username.value, password: password.value })
    })
    store.initialized = true
    await store.completeAuth(res.access_token, res.refresh_token, res.user)
    message.success('初始化成功')
    router.push('/dashboard')
  } catch (e: any) {
    message.error(e.message)
  } finally {
    loading.value = false
  }
}
</script>
