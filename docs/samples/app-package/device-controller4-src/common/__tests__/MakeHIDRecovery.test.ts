import type { Device, HID } from 'node-hid'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

import { MakeHIDRecovery } from '../MakeHIDRecovery'

describe('MakeHIDRecovery scheduling', () => {
  beforeEach(() => vi.useFakeTimers())
  afterEach(() => {
    vi.clearAllTimers()
    vi.useRealTimers()
  })

  const setup = () => {
    let connected: { hidDevice: HID }[] = []
    const findDevices = vi.fn<() => Device[]>().mockReturnValue([])
    const connect = vi.fn(() => ({
      hidDevice: ({
        close: vi.fn(),
        removeAllListeners: vi.fn()
      } as unknown) as HID
    }))
    const onChanged = vi.fn()
    const recovery = MakeHIDRecovery({
      findDevices,
      connect,
      getConnected: () => connected,
      setConnected: devices => {
        connected = devices
      },
      onChanged,
      onError: vi.fn(),
      settleDelay: 1000
    })
    return { recovery, findDevices, connect, onChanged, connected: () => connected }
  }

  it('queues a request arriving during the final settling delay', async () => {
    const { recovery, findDevices, connected } = setup()
    recovery.request()
    // Scans start at 0, 2, 5, 10 and 19 seconds, settling for one second each.
    await vi.advanceTimersByTimeAsync(19500)
    expect(findDevices).toHaveBeenCalledTimes(5)
    findDevices.mockReturnValue([{ path: 'late' } as Device])
    recovery.request()
    await vi.advanceTimersByTimeAsync(10000)
    expect(connected()).toHaveLength(1)
    expect(findDevices).toHaveBeenCalledTimes(6)
    await vi.advanceTimersByTimeAsync(60000)
    expect(findDevices).toHaveBeenCalledTimes(6)
  })

  it('coalesces overlapping requests without opening the same path twice', async () => {
    const { recovery, findDevices, connect } = setup()
    findDevices.mockReturnValue([{ path: 'same' } as Device, { path: 'same' } as Device])
    recovery.request()
    for (let i = 0; i < 20; i++) recovery.request()
    await vi.advanceTimersByTimeAsync(60000)
    expect(findDevices).toHaveBeenCalledTimes(5)
    expect(connect).toHaveBeenCalledTimes(1)
  })

  it('preserves a healthy connection when a later enumeration throws', async () => {
    const { recovery, findDevices, connect, connected, onChanged } = setup()
    findDevices.mockReturnValue([{ path: 'one' } as Device])
    recovery.request()
    await vi.advanceTimersByTimeAsync(1000)
    const handle = connected()[0].hidDevice
    findDevices.mockImplementationOnce(() => {
      throw new Error('temporary scan error')
    })
    await vi.advanceTimersByTimeAsync(60000)
    expect(connected()[0].hidDevice).toBe(handle)
    expect(handle.close).not.toHaveBeenCalled()
    expect(connect).toHaveBeenCalledTimes(1)
    expect(onChanged).toHaveBeenCalledTimes(1)
  })

  it('closes unpublished handles and clears all recovery timers on dispose', async () => {
    const { recovery, findDevices, connect, connected } = setup()
    findDevices.mockReturnValue([{ path: 'one' } as Device])
    recovery.request()
    recovery.dispose()
    await vi.advanceTimersByTimeAsync(0)
    recovery.request()
    expect(connected()).toHaveLength(0)
    expect(connect.mock.results[0].value.hidDevice.close).toHaveBeenCalledTimes(1)
    expect(vi.getTimerCount()).toBe(0)
  })

  it('starts a full new window when resuming during a canceled attempt', async () => {
    const { recovery, findDevices, connected } = setup()
    recovery.request()
    recovery.cancel()
    recovery.request()
    await vi.advanceTimersByTimeAsync(10000)
    findDevices.mockReturnValue([{ path: 'late-after-resume' } as Device])
    await vi.advanceTimersByTimeAsync(20000)
    expect(connected()).toHaveLength(1)
    expect(findDevices).toHaveBeenCalledTimes(6)
  })
})
