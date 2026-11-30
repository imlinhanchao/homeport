import { createRouter, createWebHistory } from 'vue-router'
import { useAppStore } from '@/stores/app'
import { getAccessToken } from '@/api/client'

const router = createRouter({
  history: createWebHistory(),
  routes: [
    { path: '/setup', name: 'setup', component: () => import('@/views/SetupView.vue'), meta: { public: true } },
    { path: '/login', name: 'login', component: () => import('@/views/LoginView.vue'), meta: { public: true } },
    { path: '/downloads', name: 'downloads', component: () => import('@/views/DownloadsView.vue'), meta: { optionalAuth: true } },
    { path: '/', redirect: '/dashboard' },
    { path: '/dashboard', name: 'dashboard', component: () => import('@/views/DashboardView.vue') },
    { path: '/servers/:id', name: 'server-detail', component: () => import('@/views/ServerDetailView.vue') },
    { path: '/servers', name: 'servers', component: () => import('@/views/ServersView.vue') },
    { path: '/credentials', name: 'credentials', component: () => import('@/views/CredentialsView.vue') },
    { path: '/workspace', name: 'workspace', component: () => import('@/views/WorkspaceView.vue') },
    { path: '/agent', name: 'agent', component: () => import('@/views/AgentChatView.vue') },
    { path: '/alerts', name: 'alerts', component: () => import('@/views/AlertsView.vue') },
    { path: '/settings', name: 'settings', component: () => import('@/views/SettingsView.vue') }
  ]
})

router.beforeEach(async (to) => {
  const store = useAppStore()
  if (to.name !== 'setup') {
    try {
      const initialized = await store.checkSetupStatus()
      if (!initialized) return '/setup'
    } catch {
      // ignore transient error
    }
  }
  if (to.meta.public) return true
  if (to.meta.optionalAuth) {
    if (getAccessToken() && !store.user) {
      const u = await store.loadMe()
      if (u) {
        await Promise.all([store.refreshFleet(), store.refreshAlerts()])
        store.connectEventsWS()
      }
    }
    return true
  }
  if (!getAccessToken()) return '/login'
  if (!store.user) {
    const u = await store.loadMe()
    if (!u) return '/login'
    await Promise.all([store.refreshFleet(), store.refreshAlerts()])
    store.connectEventsWS()
  }
  return true
})

export default router
