import { defineStore } from 'pinia'
import { apiFetch, clearTokens, getAccessToken, setTokens } from '@/api/client'

export interface UserInfo {
  id: string
  username: string
  role: 'admin' | 'operator' | 'viewer'
  totp_enabled: boolean
}

export interface ServerItem {
  id: string
  name: string
  group_id: string
  host: string
  port: number
  credential_id: string
  jump_server_id: string
  is_local?: boolean
  os_type?: string
  tags: string[]
  poll_interval_sec: number
  status: string
  last_seen_at: number
  os_info: string
  kernel_info: string
  cpu_model: string
  cpu_cores: number
  notes: string
  latest_metrics?: MetricsSample | null
}

export function detectServerOS(s?: Partial<ServerItem> | null): 'linux' | 'darwin' | 'windows' {
  const raw = (s?.os_type || '').toLowerCase()
  if (raw === 'windows' || raw === 'darwin' || raw === 'linux') return raw
  const info = (s?.os_info || '').toLowerCase()
  if (info.includes('windows') || info.includes('microsoft')) return 'windows'
  if (info.includes('macos') || info.includes('darwin')) return 'darwin'
  return 'linux'
}

export function serverOSLabel(s?: Partial<ServerItem> | null): string {
  const os = detectServerOS(s)
  if (os === 'windows') return 'Windows'
  if (os === 'darwin') return 'macOS'
  return 'Linux'
}

export function formatServerEndpoint(s?: Partial<ServerItem> | null): string {
  if (s?.is_local) return '本机直管 (Local)'
  return `${s?.host || ''}:${s?.port ?? 22}`
}

export interface MetricsSample {
  server_id: string
  ts: number
  load1: number
  load5: number
  load15: number
  cpu_pct: number
  mem_used: number
  mem_total: number
  mem_pct: number
  swap_used: number
  swap_total: number
  disk_used: number
  disk_total: number
  disk_pct: number
  disks: Array<{ mount: string; filesystem: string; total_bytes: number; used_bytes: number; used_pct: number }>
  disk_read_bps: number
  disk_write_bps: number
  net_rx_bps: number
  net_tx_bps: number
  uptime_sec: number
}

export interface AlertEventItem {
  id: string
  rule_id: string
  rule_name: string
  server_id: string
  server_name: string
  severity: string
  metric: string
  value: number
  threshold: number
  status: 'firing' | 'resolved'
  message: string
  acked: boolean
  fired_at: number
  resolved_at: number
}

export type ThemePreference = 'system' | 'dark' | 'light'

function resolveDarkMode(pref: ThemePreference): boolean {
  if (pref === 'system' && typeof window !== 'undefined' && window.matchMedia) {
    return window.matchMedia('(prefers-color-scheme: dark)').matches
  }
  return pref !== 'light'
}

function readStoredThemePref(): ThemePreference {
  const raw = localStorage.getItem('sm_theme')
  if (raw === 'system' || raw === 'light' || raw === 'dark') return raw
  return 'dark'
}

export const useAppStore = defineStore('app', {
  state: () => {
    const pref = readStoredThemePref()
    return {
      themePreference: pref as ThemePreference,
      darkMode: resolveDarkMode(pref),
      initialized: true,
      user: null as UserInfo | null,
      servers: [] as ServerItem[],
      groups: [] as Array<{ id: string; name: string; description: string; sort_order: number }>,
      alerts: [] as AlertEventItem[],
      wsConnected: false,
      ws: null as WebSocket | null,
      wsReconnectTimer: null as number | null
    }
  },
  getters: {
    activeAlerts: (state) => state.alerts.filter((a) => a.status === 'firing'),
    unreadAlertCount: (state) => state.alerts.filter((a) => a.status === 'firing' && !a.acked).length,
    isAdmin: (state) => state.user?.role === 'admin',
    canOperate: (state) => state.user?.role === 'admin' || state.user?.role === 'operator'
  },
  actions: {
    applyTheme() {
      this.darkMode = resolveDarkMode(this.themePreference)
      const root = document.documentElement
      if (this.darkMode) {
        root.classList.remove('light')
      } else {
        root.classList.add('light')
      }
      localStorage.setItem('sm_theme', this.themePreference)
    },
    setThemePreference(pref: ThemePreference) {
      this.themePreference = pref
      this.applyTheme()
    },
    toggleTheme() {
      this.setThemePreference(this.darkMode ? 'light' : 'dark')
    },
    async checkSetupStatus(): Promise<boolean> {
      const res = await apiFetch<{ initialized: boolean }>('/api/v1/setup/status')
      this.initialized = res.initialized
      return res.initialized
    },
    async loadMe(): Promise<UserInfo | null> {
      if (!getAccessToken()) return null
      try {
        const u = await apiFetch<UserInfo>('/api/v1/auth/me')
        this.user = u
        return u
      } catch {
        this.user = null
        return null
      }
    },
    async completeAuth(access: string, refresh: string, user: UserInfo) {
      setTokens(access, refresh)
      this.user = user
      await Promise.all([this.refreshFleet(), this.refreshAlerts()])
      this.connectEventsWS()
    },
    async logout() {
      this.disconnectEventsWS()
      const rt = localStorage.getItem('sm_refresh_token') || ''
      try {
        await apiFetch('/api/v1/auth/logout', { method: 'POST', body: JSON.stringify({ refresh_token: rt }) })
      } catch {
        // ignore
      }
      clearTokens()
      this.user = null
    },
    async refreshFleet() {
      const [srvs, grps] = await Promise.all([
        apiFetch<ServerItem[]>('/api/v1/servers'),
        apiFetch<Array<{ id: string; name: string; description: string; sort_order: number }>>('/api/v1/server-groups')
      ])
      this.servers = srvs
      this.groups = grps
    },
    async refreshAlerts() {
      this.alerts = await apiFetch<AlertEventItem[]>('/api/v1/alerts?status=all')
    },
    connectEventsWS() {
      const token = getAccessToken()
      if (!token) return
      if (this.ws && (this.ws.readyState === WebSocket.OPEN || this.ws.readyState === WebSocket.CONNECTING)) {
        return
      }
      const proto = location.protocol === 'https:' ? 'wss:' : 'ws:'
      const ws = new WebSocket(`${proto}//${location.host}/api/v1/ws/events?token=${encodeURIComponent(token)}`)
      this.ws = ws

      ws.onopen = () => {
        this.wsConnected = true
      }
      ws.onmessage = (ev) => {
        try {
          const msg = JSON.parse(ev.data)
          if (msg.type === 'server_metrics' && msg.data) {
            const d = msg.data
            const idx = this.servers.findIndex((s) => s.id === d.server_id)
            if (idx >= 0) {
              this.servers[idx].status = d.status
              if (d.sample) {
                this.servers[idx].latest_metrics = d.sample
                this.servers[idx].last_seen_at = d.sample.ts
              }
            }
          } else if (msg.type === 'alert_event' && msg.data) {
            const evItem: AlertEventItem = msg.data
            const idx = this.alerts.findIndex((a) => a.id === evItem.id)
            if (idx >= 0) {
              this.alerts[idx] = evItem
            } else {
              this.alerts.unshift(evItem)
            }
            if (evItem.status === 'firing' && 'Notification' in window && Notification.permission === 'granted') {
              new Notification(`Homeport 告警 [${evItem.severity.toUpperCase()}]`, {
                body: evItem.message
              })
            }
          }
        } catch {
          // ignore
        }
      }
      ws.onclose = () => {
        this.wsConnected = false
        this.ws = null
        if (getAccessToken()) {
          this.wsReconnectTimer = window.setTimeout(() => this.connectEventsWS(), 4000)
        }
      }
    },
    disconnectEventsWS() {
      if (this.wsReconnectTimer) {
        clearTimeout(this.wsReconnectTimer)
        this.wsReconnectTimer = null
      }
      if (this.ws) {
        this.ws.close()
        this.ws = null
      }
      this.wsConnected = false
    }
  }
})
