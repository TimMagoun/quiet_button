import { afterEach, describe, expect, it, vi } from 'vitest'

import { requiredRunners } from '../match'
import { makeDiscoveryMonitor } from '../monitor'

describe('device routing', () => {
  it.each(['darwin', 'win32', 'linux'] as const)(
    'routes current and legacy families on %s',
    platform => {
      const hid = [
        { vendorId: 0x3603, productId: 1 },
        { vendorId: 0x3603, productId: 3 },
        { vendorId: 0x16c0, productId: 0x27db },
        { vendorId: 0x20a0, productId: 0x42db },
        { vendorId: 0x3603, productId: 5, product: 'MuteMe Click' }
      ]
      expect(requiredRunners(hid, [], platform)).toEqual([
        'click1',
        'originals1',
        'originals2',
        'originals3'
      ])
      expect(requiredRunners([], [], platform)).toEqual([])
    }
  )
  it('does not start any reserved Click controller or unrelated device', () => {
    expect(
      requiredRunners(
        [
          { vendorId: 0x3603, productId: 8 },
          { vendorId: 0x3603, productId: 9 },
          { vendorId: 123, productId: 5 }
        ],
        [],
        'darwin'
      )
    ).toEqual([])
  })
  it('preserves the Linux product-ID fallback when the Click product string is missing', () => {
    const device = { vendorId: 0x3603, productId: 6 }
    expect(requiredRunners([device], [], 'linux')).toEqual(['click1'])
    expect(requiredRunners([device], [], 'darwin')).toEqual(['originals1'])
    expect(requiredRunners([{ ...device, product: 'MuteMe Click' }], [], 'darwin')).toEqual([
      'click1'
    ])
  })
  it('routes serial candidates using the existing platform-specific discovery rules', () => {
    expect(
      requiredRunners(
        [],
        [{ path: '/dev/cu.test', manufacturer: 'commutesync', serialNumber: 'MuteSync Button' }],
        'darwin'
      )
    ).toEqual(['originals4'])
    expect(requiredRunners([], [{ path: 'COM3', manufacturer: 'Silicon Labs' }], 'win32')).toEqual([
      'originals4'
    ])
    expect(
      requiredRunners([], [{ path: '/dev/ttyUSB0', vendorId: '10c4', productId: 'ea60' }], 'linux')
    ).toEqual(['originals4'])
    expect(
      requiredRunners([], [{ path: '/dev/cu.test', manufacturer: 'Unrelated' }], 'darwin')
    ).toEqual([])
    expect(
      requiredRunners([], [{ path: '/dev/ttyUSB0', vendorId: '1234', productId: '5678' }], 'linux')
    ).toEqual([])
  })
})

describe('shared enumeration', () => {
  afterEach(() => {
    vi.clearAllTimers()
    vi.useRealTimers()
  })
  const setup = (platform: NodeJS.Platform = 'win32') => {
    vi.useFakeTimers()
    const options = {
      platform,
      hidDevices: vi.fn(() => [{ vendorId: 0x3603, productId: 1 }]),
      serialPorts: vi.fn(async () => []),
      publish: vi.fn(),
      onError: vi.fn()
    }
    return { ...options, monitor: makeDiscoveryMonitor(options) }
  }
  it('discovers at startup and after USB changes, without continuous Windows polling', async () => {
    const s = setup()
    s.monitor.resume()
    await vi.advanceTimersByTimeAsync(8000)
    expect(s.publish).toHaveBeenLastCalledWith(['originals1'])
    expect(s.hidDevices).toHaveBeenCalledTimes(4)
    await vi.advanceTimersByTimeAsync(120_000)
    expect(s.hidDevices).toHaveBeenCalledTimes(4)
    s.hidDevices.mockReturnValue([])
    s.monitor.rescan()
    await vi.advanceTimersByTimeAsync(0)
    expect(s.publish).toHaveBeenLastCalledWith([])
  })
  it('does not publish a false disconnect on enumeration errors and retries', async () => {
    const s = setup()
    s.hidDevices.mockImplementationOnce(() => {
      throw new Error('unavailable')
    })
    s.monitor.resume()
    await vi.advanceTimersByTimeAsync(0)
    expect(s.publish).not.toHaveBeenCalled()
    expect(s.onError).toHaveBeenCalledTimes(1)
    await vi.advanceTimersByTimeAsync(5000)
    expect(s.publish).toHaveBeenLastCalledWith(['originals1'])
  })
  it('ignores stale in-flight scans across suspend and resumes discovery', async () => {
    const s = setup()
    let resolve: (value: []) => void
    s.serialPorts.mockImplementationOnce(
      () =>
        new Promise(r => {
          resolve = r
        })
    )
    s.monitor.resume()
    await vi.advanceTimersByTimeAsync(0)
    s.monitor.suspend()
    resolve!([])
    await vi.advanceTimersByTimeAsync(120_000)
    expect(s.publish).not.toHaveBeenCalled()
    s.monitor.resume()
    await vi.advanceTimersByTimeAsync(0)
    expect(s.publish).toHaveBeenCalledWith(['originals1'])
  })
  it.each(['darwin', 'linux'] as const)('reconciles missed notifications on %s', async platform => {
    const s = setup(platform)
    s.monitor.resume()
    await vi.advanceTimersByTimeAsync(8000)
    s.hidDevices.mockReturnValue([])
    await vi.advanceTimersByTimeAsync(12_000)
    expect(s.publish).toHaveBeenLastCalledWith([])
  })
})
