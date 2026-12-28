import { HidDevice, requiredRunners, RunnerId, SerialDevice } from './match'

export const makeDiscoveryMonitor = (options: {
  platform: NodeJS.Platform
  hidDevices: () => HidDevice[]
  serialPorts: () => Promise<SerialDevice[]>
  publish: (runners: RunnerId[]) => void
  onError: (error: unknown) => void
}) => {
  let paused = true
  let generation = 0
  let scanning = false
  let scanAgain = false
  let interval: NodeJS.Timeout | null = null
  const timers = new Set<NodeJS.Timeout>()
  const later = (delay: number) => {
    const timer = setTimeout(() => {
      timers.delete(timer)
      void scan()
    }, delay)
    timers.add(timer)
  }
  const scan = async () => {
    if (paused) return
    if (scanning) {
      scanAgain = true
      return
    }
    scanning = true
    const currentGeneration = generation
    try {
      const hid = options.hidDevices()
      const ports = await options.serialPorts()
      if (!paused && generation === currentGeneration) {
        options.publish(requiredRunners(hid, ports, options.platform))
      }
    } catch (error) {
      // An enumeration failure is not evidence of a disconnect. Keep the last
      // known requirement and retry instead of shutting down working devices.
      options.onError(error)
      if (!paused) later(5000)
    } finally {
      scanning = false
      if (scanAgain) {
        scanAgain = false
        if (!paused) later(0)
      }
    }
  }
  const rescan = () => {
    if (paused) return
    timers.forEach(clearTimeout)
    timers.clear()
    // Enumeration may lag a USB event, especially through hubs or after wake.
    ;[0, 1000, 3000, 8000].forEach(later)
  }
  const suspend = () => {
    paused = true
    generation++
    timers.forEach(clearTimeout)
    timers.clear()
    if (interval) clearInterval(interval)
    interval = null
  }
  const resume = (pollFallback = false) => {
    suspend()
    paused = false
    rescan()
    // Preserve the existing Windows policy: no continuous HID enumeration
    // while USB notifications work. Other platforms reconcile missed events.
    if (options.platform !== 'win32' || pollFallback)
      interval = setInterval(() => void scan(), 20_000)
  }
  return { rescan, suspend, resume }
}
