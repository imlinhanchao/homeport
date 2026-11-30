<template>
  <n-config-provider :theme="store.darkMode ? darkTheme : null" :theme-overrides="themeOverrides">
    <n-message-provider>
      <n-dialog-provider>
        <template v-if="isPublicRoute">
          <router-view />
        </template>
        <AppShell v-else>
          <router-view v-slot="{ Component }">
            <keep-alive :include="['WorkspaceView', 'AgentChatView']">
              <component :is="Component" />
            </keep-alive>
          </router-view>
        </AppShell>
      </n-dialog-provider>
    </n-message-provider>
  </n-config-provider>
</template>

<script setup lang="ts">
import { computed, onMounted } from 'vue'
import { useRoute } from 'vue-router'
import { NConfigProvider, NMessageProvider, NDialogProvider, darkTheme, type GlobalThemeOverrides } from 'naive-ui'
import { useAppStore } from '@/stores/app'
import AppShell from '@/components/AppShell.vue'

const store = useAppStore()
const route = useRoute()

const isPublicRoute = computed(() => Boolean(route.meta?.public) || (Boolean(route.meta?.optionalAuth) && !store.user))

const themeOverrides = computed<GlobalThemeOverrides>(() => ({
  common: {
    primaryColor: '#38bdf8',
    primaryColorHover: '#7dd3fc',
    primaryColorPressed: '#0284c7',
    borderRadius: '8px',
    bodyColor: store.darkMode ? '#0b0f17' : '#f4f6fa',
    cardColor: store.darkMode ? '#111827' : '#ffffff',
    modalColor: store.darkMode ? '#111827' : '#ffffff',
    popoverColor: store.darkMode ? '#172033' : '#ffffff'
  }
}))

onMounted(() => {
  store.applyTheme()
})
</script>
