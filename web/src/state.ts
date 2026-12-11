import { useEffect, useState } from 'react'
import { browserDemo, request } from './api'
import { errorText } from './format'

export function useRemote<T>(path: string | null, revision = 0) {
  const [state, setState] = useState<{ path: string; data: T | null; error: string }>({ path: '', data: null, error: '' })
  useEffect(() => {
    if (!path) return
    const controller = new AbortController()
    void request<T>(path, { signal: controller.signal })
      .then(data => setState({ path, data, error: '' }))
      .catch(error => {
        if (!controller.signal.aborted)
          setState(previous => ({ path, data: previous.path === path ? previous.data : null, error: errorText(error) }))
      })
    return () => controller.abort()
  }, [path, revision])
  return state.path === path ? state : { data: null, error: '' }
}

export function useStream() {
  const [connection, setConnection] = useState<'connecting' | 'live' | 'offline'>('connecting')
  const [sequence, setSequence] = useState(0)
  useEffect(() => {
    if (browserDemo) return
    const stream = new EventSource('/api/stream')
    stream.onopen = () => setConnection('live')
    stream.onerror = () => setConnection('offline')
    stream.addEventListener('journal', (event: MessageEvent<string>) => {
      const next = Number(event.lastEventId)
      if (Number.isSafeInteger(next)) setSequence(next)
    })
    return () => stream.close()
  }, [])
  return { connection, sequence }
}
