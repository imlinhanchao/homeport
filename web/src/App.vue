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

const themeOverrides = computed<GlobalThemeOverrides>(() => {
  const dark = store.darkMode
  return {
    common: {
      primaryColor: dark ? '#f2a33c' : '#b45f06',
      primaryColorHover: dark ? '#f6b863' : '#984f04',
      primaryColorPressed: dark ? '#d98b26' : '#7f4203',
      primaryColorSuppl: dark ? '#f2a33c' : '#b45f06',
      infoColor: dark ? '#38bdf8' : '#0284c7',
      successColor: dark ? '#10b981' : '#059669',
      warningColor: dark ? '#facc15' : '#d97706',
      errorColor: dark ? '#f43f5e' : '#dc2626',
      borderRadius: '10px',
      fontSize: '14px',
      fontSizeMedium: '14px',
      fontSizeLarge: '15px',
      fontFamilyMono: "ui-monospace, SFMono-Regular, 'SF Mono', Menlo, Consolas, 'Liberation Mono', 'Noto Sans Mono CJK SC', monospace",
      bodyColor: dark ? '#08131e' : '#f5f7f9',
      cardColor: dark ? '#0d1c2b' : '#ffffff',
      modalColor: dark ? '#0d1c2b' : '#ffffff',
      popoverColor: dark ? '#13263a' : '#ffffff',
      tableColor: dark ? '#0d1c2b' : '#ffffff',
      tableColorHover: dark ? '#13263a' : '#f8fafc',
      inputColor: dark ? '#13263a' : '#f8fafc',
      textColorBase: dark ? '#f5f7f9' : '#0a1b2a',
      textColor1: dark ? '#f5f7f9' : '#0a1b2a',
      textColor2: dark ? '#c6d2df' : '#33475b',
      textColor3: dark ? '#889bb0' : '#566b80',
      borderColor: dark ? '#1f364e' : '#dce4ec',
      dividerColor: dark ? '#1f364e' : '#dce4ec'
    },
    Button: {
      textColorPrimary: dark ? '#0a1b2a' : '#ffffff',
      textColorHoverPrimary: dark ? '#0a1b2a' : '#ffffff',
      textColorPressedPrimary: dark ? '#0a1b2a' : '#ffffff',
      textColorFocusPrimary: dark ? '#0a1b2a' : '#ffffff',
      fontWeight: '500'
    },
    DataTable: {
      thColor: dark ? '#13263a' : '#f8fafc',
      thTextColor: dark ? '#c6d2df' : '#33475b',
      tdColor: dark ? '#0d1c2b' : '#ffffff',
      tdColorHover: dark ? '#13263a' : '#f8fafc',
      borderColor: dark ? '#1f364e' : '#dce4ec',
      fontSizeMedium: '14px'
    }
  }
})

onMounted(() => {
  store.applyTheme()
})
</script>
