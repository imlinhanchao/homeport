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
import { computed, onBeforeUnmount, onMounted } from 'vue'
import { useRoute } from 'vue-router'
import { NConfigProvider, NMessageProvider, NDialogProvider, darkTheme, type GlobalThemeOverrides } from 'naive-ui'
import { useAppStore } from '@/stores/app'
import AppShell from '@/components/AppShell.vue'

const store = useAppStore()
const route = useRoute()

const isPublicRoute = computed(() => Boolean(route.meta?.public) || (Boolean(route.meta?.optionalAuth) && !store.user))

const themeOverrides = computed<GlobalThemeOverrides>(() => {
  const dark = store.darkMode
  return {
    common: {
      primaryColor: dark ? '#f2a33c' : '#d98218',
      primaryColorHover: dark ? '#f6b763' : '#b86c0e',
      primaryColorPressed: dark ? '#e08e24' : '#9c590a',
      primaryColorSuppl: dark ? '#f2a33c' : '#d98218',
      infoColor: dark ? '#38bdf8' : '#0284c7',
      successColor: dark ? '#22c55e' : '#16a34a',
      warningColor: dark ? '#f59e0b' : '#d97706',
      errorColor: dark ? '#ef4444' : '#dc2626',
      borderRadius: '12px',
      fontSize: '14px',
      fontSizeMedium: '14px',
      fontSizeLarge: '15px',
      fontFamilyMono: "ui-monospace, SFMono-Regular, 'SF Mono', Menlo, Consolas, 'Liberation Mono', 'Noto Sans Mono CJK SC', monospace",
      bodyColor: dark ? '#0a0d12' : '#f4f5f7',
      cardColor: dark ? '#131820' : '#ffffff',
      modalColor: dark ? '#131820' : '#ffffff',
      popoverColor: dark ? '#1a212c' : '#ffffff',
      tableColor: dark ? '#131820' : '#ffffff',
      tableColorHover: dark ? '#1a212c' : '#eceff3',
      inputColor: dark ? '#1a212c' : '#eceff3',
      textColorBase: dark ? '#f3f5f8' : '#0f141b',
      textColor1: dark ? '#f3f5f8' : '#0f141b',
      textColor2: dark ? '#a7b3c4' : '#475569',
      textColor3: dark ? '#6e7c91' : '#7b8798',
      borderColor: dark ? '#232c3a' : '#e3e7ee',
      dividerColor: dark ? '#232c3a' : '#e3e7ee'
    },
    Button: {
      textColorPrimary: dark ? '#1a1002' : '#ffffff',
      textColorHoverPrimary: dark ? '#1a1002' : '#ffffff',
      textColorPressedPrimary: dark ? '#1a1002' : '#ffffff',
      textColorFocusPrimary: dark ? '#1a1002' : '#ffffff',
      fontWeight: '600',
      borderRadiusMedium: '12px',
      borderRadiusLarge: '14px'
    },
    Input: {
      border: '1px solid transparent',
      borderHover: dark ? '1px solid #334054' : '1px solid #cbd2dd',
      borderFocus: dark ? '1px solid #f2a33c' : '1px solid #d98218',
      borderRadius: '12px'
    },
    Switch: {
      railColorActive: dark ? '#22c55e' : '#16a34a'
    },
    DataTable: {
      thColor: dark ? '#1a212c' : '#eceff3',
      thTextColor: dark ? '#a7b3c4' : '#475569',
      tdColor: dark ? '#131820' : '#ffffff',
      tdColorHover: dark ? '#1a212c' : '#eceff3',
      borderColor: dark ? '#232c3a' : '#e3e7ee',
      fontSizeMedium: '14px'
    }
  }
})

let colorMQ: MediaQueryList | null = null
const onSystemThemeChange = () => {
  if (store.themePreference === 'system') {
    store.applyTheme()
  }
}

onMounted(() => {
  store.applyTheme()
  if (typeof window !== 'undefined' && window.matchMedia) {
    colorMQ = window.matchMedia('(prefers-color-scheme: dark)')
    colorMQ.addEventListener('change', onSystemThemeChange)
  }
})

onBeforeUnmount(() => {
  colorMQ?.removeEventListener('change', onSystemThemeChange)
})
</script>
