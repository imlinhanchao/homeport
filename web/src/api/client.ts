export interface ApiError {
  error: string
}

const ACCESS_KEY = 'sm_access_token'
const REFRESH_KEY = 'sm_refresh_token'

export function getAccessToken(): string {
  return localStorage.getItem(ACCESS_KEY) || ''
}

export function getRefreshToken(): string {
  return localStorage.getItem(REFRESH_KEY) || ''
}

export function setTokens(access: string, refresh: string) {
  localStorage.setItem(ACCESS_KEY, access)
  localStorage.setItem(REFRESH_KEY, refresh)
}

export function clearTokens() {
  localStorage.removeItem(ACCESS_KEY)
  localStorage.removeItem(REFRESH_KEY)
}

let refreshPromise: Promise<boolean> | null = null

async function tryRefresh(): Promise<boolean> {
  if (refreshPromise) return refreshPromise
  refreshPromise = (async () => {
    const rt = getRefreshToken()
    if (!rt) return false
    try {
      const res = await fetch('/api/v1/auth/refresh', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ refresh_token: rt })
      })
      if (!res.ok) {
        clearTokens()
        return false
      }
      const data = await res.json()
      setTokens(data.access_token, data.refresh_token)
      return true
    } catch {
      return false
    } finally {
      refreshPromise = null
    }
  })()
  return refreshPromise
}

export async function apiFetch<T = any>(path: string, init: RequestInit = {}): Promise<T> {
  const headers = new Headers(init.headers || {})
  const token = getAccessToken()
  if (token) headers.set('Authorization', `Bearer ${token}`)
  if (!(init.body instanceof FormData) && init.body && !headers.has('Content-Type')) {
    headers.set('Content-Type', 'application/json')
  }

  let res = await fetch(path, { ...init, headers })
  if (res.status === 401 && getRefreshToken()) {
    const ok = await tryRefresh()
    if (ok) {
      headers.set('Authorization', `Bearer ${getAccessToken()}`)
      res = await fetch(path, { ...init, headers })
    }
  }
  if (!res.ok) {
    let msg = `HTTP ${res.status}`
    try {
      const errData = await res.json()
      if (errData?.error) msg = errData.error
    } catch {
      // ignore
    }
    throw new Error(msg)
  }
  const ct = res.headers.get('Content-Type') || ''
  if (ct.includes('application/json')) {
    return (await res.json()) as T
  }
  return (await res.text()) as unknown as T
}

export interface SSEHandlers {
  onEvent: (event: string, data: any) => void
  onError?: (err: Error) => void
  signal?: AbortSignal
}

export async function postSSE(path: string, body: any, handlers: SSEHandlers): Promise<void> {
  const headers: Record<string, string> = {
    'Content-Type': 'application/json'
  }
  const token = getAccessToken()
  if (token) headers['Authorization'] = `Bearer ${token}`

  let res = await fetch(path, {
    method: 'POST',
    headers,
    body: JSON.stringify(body),
    signal: handlers.signal
  })
  if (res.status === 401 && getRefreshToken()) {
    const ok = await tryRefresh()
    if (ok) {
      headers['Authorization'] = `Bearer ${getAccessToken()}`
      res = await fetch(path, {
        method: 'POST',
        headers,
        body: JSON.stringify(body),
        signal: handlers.signal
      })
    }
  }
  if (!res.ok || !res.body) {
    const txt = await res.text().catch(() => '')
    throw new Error(txt || `SSE HTTP ${res.status}`)
  }

  const reader = res.body.getReader()
  const decoder = new TextDecoder()
  let buf = ''
  let currentEvent = 'message'

  while (true) {
    const { done, value } = await reader.read()
    if (done) break
    buf += decoder.decode(value, { stream: true })
    const lines = buf.split('\n')
    buf = lines.pop() || ''
    for (const rawLine of lines) {
      const line = rawLine.replace(/\r$/, '')
      if (line.startsWith('event:')) {
        currentEvent = line.slice(6).trim()
      } else if (line.startsWith('data:')) {
        const dataStr = line.slice(5).trim()
        try {
          const parsed = JSON.parse(dataStr)
          handlers.onEvent(currentEvent, parsed)
        } catch {
          handlers.onEvent(currentEvent, dataStr)
        }
      }
    }
  }
}

export function formatBytes(bytes: number): string {
  if (!bytes || bytes <= 0) return '0 B'
  const units = ['B', 'KB', 'MB', 'GB', 'TB']
  let idx = 0
  let v = bytes
  while (v >= 1024 && idx < units.length - 1) {
    v /= 1024
    idx++
  }
  return `${v.toFixed(v >= 100 || idx === 0 ? 0 : 1)} ${units[idx]}`
}

export function formatRate(bps: number): string {
  return `${formatBytes(bps)}/s`
}

export function formatUptime(sec: number): string {
  if (!sec || sec <= 0) return '-'
  const d = Math.floor(sec / 86400)
  const h = Math.floor((sec % 86400) / 3600)
  const m = Math.floor((sec % 3600) / 60)
  if (d > 0) return `${d}d ${h}h`
  if (h > 0) return `${h}h ${m}m`
  return `${m}m`
}
