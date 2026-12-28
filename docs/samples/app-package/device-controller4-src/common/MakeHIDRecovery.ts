import type { Device, HID } from 'node-hid'

type Options<T extends { hidDevice: HID }> = {
  findDevices: () => Device[]
  connect: (device: Device) => T
  getConnected: () => T[]
  setConnected: (devices: T[]) => void
  onChanged: () => void
  onError: (error: unknown) => void
  settleDelay?: number
}

// A bounded discovery window for Windows, where idle enumeration is avoided.
// Keep checking briefly even after a successful open: another device on the
// same dock may appear later. Healthy handles are retained by their HID path.
export const MakeHIDRecovery = <T extends { hidDevice: HID }>(options: Options<T>) => {
  const handles = new Map<string, T>()
  const invalidHandles = new WeakSet<HID>()
  const failedPaths = new Set<string>()
  let timer: NodeJS.Timeout | null = null
  let settleTimer: NodeJS.Timeout | null = null
  let finishSettling: (() => void) | null = null
  let generation = 0
  let running = false
  let remaining = 0
  let pending = false
  let disposed = false

  const close = (device: T) => {
    try {
      device.hidDevice.removeAllListeners()
      device.hidDevice.close()
    } catch (error) {
      options.onError(error)
    }
  }

  const publish = (devices: T[]) => {
    const previous = options.getConnected()
    if (
      previous.length === devices.length &&
      previous.every((device, i) => device === devices[i])
    ) {
      return
    }
    options.setConnected(devices)
    options.onChanged()
  }

  const schedule = (delay: number) => {
    timer = setTimeout(() => {
      timer = null
      void run()
    }, delay)
  }

  const run = async () => {
    const currentGeneration = generation
    running = true
    pending = false
    remaining--
    try {
      // Enumerate before touching handles: an enumeration failure must not
      // disconnect working devices.
      const devices = options.findDevices()
      const paths = new Set(devices.map(device => device.path))
      for (const [path, device] of handles) {
        if (!paths.has(path) || invalidHandles.has(device.hidDevice)) {
          handles.delete(path)
          close(device)
        }
      }
      // Stop writes to removed handles before the Click settling delay.
      publish(options.getConnected().filter(device => [...handles.values()].includes(device)))
      for (const device of devices) {
        if (!device.path || handles.has(device.path)) continue
        try {
          handles.set(device.path, options.connect(device))
          failedPaths.delete(device.path)
        } catch (error) {
          if (!failedPaths.has(device.path)) options.onError(error)
          failedPaths.add(device.path)
        }
      }
      if (options.settleDelay) {
        await new Promise<void>(resolve => {
          finishSettling = resolve
          settleTimer = setTimeout(() => {
            settleTimer = null
            finishSettling = null
            resolve()
          }, options.settleDelay)
        })
      }
      if (currentGeneration === generation) publish([...handles.values()])
    } catch (error) {
      options.onError(error)
    } finally {
      running = false
      if (currentGeneration !== generation) {
        // A resume/request may have arrived while a canceled attempt unwound.
        if (pending && !disposed) {
          remaining = 5
          schedule(0)
        }
      } else if (!disposed && (remaining > 0 || pending)) {
        // Requests during the final attempt still get one follow-up. Requests
        // during a window otherwise coalesce without restarting its budget.
        if (remaining === 0) remaining = 1
        schedule(Math.min(8000, 1000 * Math.pow(2, 4 - remaining)))
      }
    }
  }

  const request = () => {
    if (disposed) return
    if (!running && !timer) remaining = 5
    pending = true
    if (!running && !timer) void run()
  }

  const cancel = () => {
    generation++
    remaining = 0
    pending = false
    if (timer) clearTimeout(timer)
    timer = null
    if (settleTimer) clearTimeout(settleTimer)
    settleTimer = null
    if (finishSettling) finishSettling()
    finishSettling = null
    // The SDK closes published handles on suspend/kill. Close unpublished
    // handles here so canceling Click's settling delay cannot leak an open.
    const published = new Set(options.getConnected())
    for (const device of handles.values()) {
      if (!published.has(device)) close(device)
    }
    handles.clear()
    failedPaths.clear()
  }

  return {
    request,
    invalidate: (handle: HID) => {
      invalidHandles.add(handle)
      request()
    },
    cancel,
    dispose: () => {
      disposed = true
      cancel()
    }
  }
}
