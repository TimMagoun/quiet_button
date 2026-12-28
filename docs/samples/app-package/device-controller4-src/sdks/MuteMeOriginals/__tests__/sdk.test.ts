import os from 'os'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

const mocks = vi.hoisted(() => ({
  list: vi.fn(),
  handles: [] as any[],
  deferOpen: false,
  usbHandlers: new Map<string, (...args: any[]) => void>(),
  stopMonitoring: vi.fn()
}))

vi.mock('serialport', async () => {
  const { EventEmitter } = await import('events')
  return {
    SerialPort: class extends EventEmitter {
      static list = mocks.list
      path: string
      isOpen = false
      opening = false
      finishOpen = (_error?: Error) => {}
      write = vi.fn((_data: Buffer, callback: (error?: Error) => void) => {
        callback()
        return true
      })
      drain = vi.fn((callback: (error?: Error) => void) => callback())
      close = vi.fn((callback: (error?: Error) => void) => {
        this.isOpen = false
        this.emit('close')
        callback()
      })
      constructor({ path }: { path: string }) {
        super()
        this.path = path
        mocks.handles.push(this)
      }
      open(callback: (error?: Error) => void) {
        this.opening = true
        this.finishOpen = (error?: Error) => {
          this.opening = false
          if (error) {
            callback(error)
            return
          }
          this.isOpen = true
          this.emit('open')
          callback()
        }
        if (!mocks.deferOpen) setTimeout(this.finishOpen, 0)
      }
    }
  }
})
vi.mock('usb-detection', () => ({
  startMonitoring: vi.fn(),
  stopMonitoring: mocks.stopMonitoring,
  on: (event: string, callback: (...args: any[]) => void) => mocks.usbHandlers.set(event, callback)
}))
vi.mock('../../../common/MakeLogger', () => ({
  MakeLogger: () => Object.assign(vi.fn(), { error: vi.fn() })
}))

const offPattern = Buffer.from([65, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
const portInfo = (path = '/dev/cu.one') => ({
  path,
  manufacturer: 'commutesync',
  serialNumber: `MuteSync Button ${path}`,
  vendorId: '10c4',
  productId: 'ea60'
})

describe('MuteSync serial shutdown', () => {
  let sdk: typeof import('../sdk').default
  const task = async (type: string, payload?: any) => {
    let result: any
    await sdk.handleTask({ type, payload, taskId: 'test' }, value => {
      result = value
    })
    return result
  }
  const connect = async (ports = [portInfo()]) => {
    mocks.list.mockResolvedValue(ports)
    await task('init', {
      config: {
        states: {
          bright: { effect: 'bright', color: 'red' },
          pulse: { effect: 'fastPulse', color: 'green' }
        }
      }
    })
    await vi.advanceTimersByTimeAsync(2100)
    expect(await task('getConnectedDevices')).toHaveLength(ports.length)
    return mocks.handles
  }

  beforeEach(async () => {
    vi.useFakeTimers()
    vi.resetModules()
    vi.spyOn(os, 'platform').mockReturnValue('darwin')
    mocks.list.mockReset().mockResolvedValue([])
    mocks.handles.length = 0
    mocks.deferOpen = false
    mocks.usbHandlers.clear()
    mocks.stopMonitoring.mockClear()
    sdk = (await import('../sdk')).default
  })

  afterEach(() => {
    void sdk.kill()
    vi.clearAllTimers()
    vi.useRealTimers()
    vi.restoreAllMocks()
  })

  it('writes and drains two off frames 100 ms apart, then waits 250 ms and closes before completing repeated shutdown requests', async () => {
    const [port] = await connect()
    let finishWrite!: () => void
    let finishDrain!: () => void
    let finishClose!: () => void
    port.write.mockImplementation((_data: Buffer, callback: () => void) => {
      finishWrite = callback
      return true
    })
    port.drain.mockImplementation((callback: () => void) => {
      finishDrain = callback
    })
    port.close.mockImplementation((callback: () => void) => {
      finishClose = () => {
        port.isOpen = false
        port.emit('close')
        callback()
      }
    })

    const first = sdk.kill()
    const second = sdk.kill()
    const finished = vi.fn()
    const completion = Promise.all([first, second]).then(finished)
    await vi.advanceTimersByTimeAsync(0)
    expect(port.write).toHaveBeenCalledTimes(1)
    expect(port.write).toHaveBeenLastCalledWith(offPattern, expect.any(Function))
    expect(port.drain).not.toHaveBeenCalled()
    expect(port.close).not.toHaveBeenCalled()
    expect(finished).not.toHaveBeenCalled()

    finishWrite()
    await vi.advanceTimersByTimeAsync(0)
    expect(port.drain).toHaveBeenCalledTimes(1)
    expect(port.close).not.toHaveBeenCalled()
    expect(finished).not.toHaveBeenCalled()

    finishDrain()
    await vi.advanceTimersByTimeAsync(99)
    expect(port.write).toHaveBeenCalledTimes(1)
    expect(port.close).not.toHaveBeenCalled()
    expect(finished).not.toHaveBeenCalled()
    await vi.advanceTimersByTimeAsync(1)
    expect(port.write).toHaveBeenCalledTimes(2)
    expect(port.write).toHaveBeenLastCalledWith(offPattern, expect.any(Function))
    expect(port.drain).toHaveBeenCalledTimes(1)
    expect(port.close).not.toHaveBeenCalled()

    finishWrite()
    await vi.advanceTimersByTimeAsync(0)
    expect(port.drain).toHaveBeenCalledTimes(2)
    expect(port.close).not.toHaveBeenCalled()
    expect(finished).not.toHaveBeenCalled()

    finishDrain()
    await vi.advanceTimersByTimeAsync(249)
    expect(port.close).not.toHaveBeenCalled()
    expect(finished).not.toHaveBeenCalled()
    await vi.advanceTimersByTimeAsync(1)
    expect(port.close).toHaveBeenCalledTimes(1)
    expect(finished).not.toHaveBeenCalled()

    finishClose()
    await completion
    expect(finished).toHaveBeenCalledTimes(1)
    expect(await task('getConnectedDevices')).toEqual([])
  })

  it('waits for an in-progress port open, then turns off and closes the device', async () => {
    mocks.deferOpen = true
    const [port] = await connect()
    expect(port.isOpen).toBe(false)
    const finished = vi.fn()
    const shutdown = sdk.kill().then(finished)
    await vi.advanceTimersByTimeAsync(0)
    expect(finished).not.toHaveBeenCalled()
    expect(port.write).not.toHaveBeenCalled()

    port.finishOpen()
    await vi.advanceTimersByTimeAsync(350)
    await shutdown
    expect(port.write).toHaveBeenCalledTimes(2)
    expect(port.write).toHaveBeenLastCalledWith(offPattern, expect.any(Function))
    expect(port.drain).toHaveBeenCalledTimes(2)
    expect(port.close).toHaveBeenCalledTimes(1)
    expect(await task('getConnectedDevices')).toEqual([])
  })

  it('completes shutdown if an in-progress port open fails through its callback', async () => {
    mocks.deferOpen = true
    const [port] = await connect()
    const finished = vi.fn()
    const shutdown = sdk.kill().then(finished)
    await vi.advanceTimersByTimeAsync(0)
    expect(finished).not.toHaveBeenCalled()

    port.finishOpen(new Error('Cannot lock port'))
    await shutdown
    await vi.advanceTimersByTimeAsync(5000)
    expect(port.opening).toBe(false)
    expect(port.write).not.toHaveBeenCalled()
    expect(port.close).not.toHaveBeenCalled()
    expect(await task('getConnectedDevices')).toEqual([])
  })

  it('turns off and drains every connected device before closing their ports', async () => {
    const ports = await connect([portInfo(), portInfo('/dev/cu.two')])
    await task('changeState', { state: 'bright' })
    const shutdown = sdk.kill()
    await vi.advanceTimersByTimeAsync(350)
    await shutdown

    for (const port of ports) {
      expect(port.write.mock.calls.slice(-2).map(([pattern]: [Buffer]) => pattern)).toEqual([
        offPattern,
        offPattern
      ])
      expect(port.drain).toHaveBeenCalledTimes(2)
      expect(port.close).toHaveBeenCalledTimes(1)
      expect(port.drain.mock.invocationCallOrder[1]).toBeLessThan(
        port.close.mock.invocationCallOrder[0]
      )
    }
    expect(await task('getConnectedDevices')).toEqual([])
    expect(mocks.stopMonitoring).toHaveBeenCalledTimes(1)
  })

  it.each(['write', 'drain'] as const)('still closes the port when %s fails', async operation => {
    const [port] = await connect()
    if (operation === 'write') {
      port.write.mockImplementationOnce((_data: Buffer, callback: (error: Error) => void) => {
        callback(new Error('device disconnected'))
        return false
      })
    } else {
      port.drain.mockImplementationOnce((callback: (error: Error) => void) => {
        callback(new Error('device disconnected'))
      })
    }

    await sdk.kill()
    expect(port.close).toHaveBeenCalledTimes(1)
    expect(await task('getConnectedDevices')).toEqual([])
  })

  it('handles a stream error emitted after the off-write callback while closing another device', async () => {
    const [disconnected, healthy] = await connect([portInfo(), portInfo('/dev/cu.two')])
    disconnected.write.mockImplementationOnce((_data: Buffer, callback: (error: Error) => void) => {
      const error = new Error('device disconnected')
      disconnected.isOpen = false
      callback(error)
      disconnected.emit('error', error)
      return false
    })

    const shutdown = sdk.kill()
    await vi.advanceTimersByTimeAsync(350)
    await expect(shutdown).resolves.toBeUndefined()
    expect(healthy.write).toHaveBeenCalledTimes(2)
    expect(healthy.write).toHaveBeenLastCalledWith(offPattern, expect.any(Function))
    expect(healthy.drain).toHaveBeenCalledTimes(2)
    expect(healthy.close).toHaveBeenCalledTimes(1)
    expect(await task('getConnectedDevices')).toEqual([])
  })

  it.each(['bright', 'pulse'])(
    'stops %s updates and queued state writes during shutdown',
    async state => {
      const [port] = await connect()
      await task('changeState', { state })
      await vi.advanceTimersByTimeAsync(100)
      expect(port.write).toHaveBeenCalled()
      port.write.mockClear()
      let finishDrain!: () => void
      port.drain.mockImplementation((callback: () => void) => {
        finishDrain = callback
      })

      const queuedState = task('changeState', { state: 'bright' })
      const shutdown = sdk.kill()
      await queuedState
      await task('changeState', { state: 'pulse' })
      await vi.advanceTimersByTimeAsync(5000)
      expect(port.write).toHaveBeenCalledTimes(1)
      expect(port.write).toHaveBeenLastCalledWith(offPattern, expect.any(Function))
      expect(port.close).not.toHaveBeenCalled()
      finishDrain()
      await task('changeState', { state: 'bright' })
      await vi.advanceTimersByTimeAsync(99)
      expect(port.write).toHaveBeenCalledTimes(1)
      await vi.advanceTimersByTimeAsync(1)
      expect(port.write).toHaveBeenCalledTimes(2)
      expect(port.write).toHaveBeenLastCalledWith(offPattern, expect.any(Function))
      finishDrain()
      await task('changeState', { state: 'pulse' })
      await vi.advanceTimersByTimeAsync(249)
      expect(port.write).toHaveBeenCalledTimes(2)
      expect(port.write).toHaveBeenLastCalledWith(offPattern, expect.any(Function))
      expect(port.close).not.toHaveBeenCalled()
      await vi.advanceTimersByTimeAsync(1)
      await shutdown
    }
  )

  it.each(['testLeds', 'restartDevice'])(
    'stops an in-progress %s sequence before it can relight the LEDs',
    async type => {
      const [port] = await connect()
      const sequence = task(type)
      expect(port.write).toHaveBeenCalled()
      port.write.mockClear()
      let finishDrain!: () => void
      port.drain.mockImplementation((callback: () => void) => {
        finishDrain = callback
      })

      const shutdown = sdk.kill()
      await vi.advanceTimersByTimeAsync(5000)
      await sequence
      expect(port.write).toHaveBeenCalledTimes(1)
      expect(port.write).toHaveBeenLastCalledWith(offPattern, expect.any(Function))
      finishDrain()
      await vi.advanceTimersByTimeAsync(100)
      expect(port.write).toHaveBeenCalledTimes(2)
      expect(port.write).toHaveBeenLastCalledWith(offPattern, expect.any(Function))
      finishDrain()
      await vi.advanceTimersByTimeAsync(250)
      await shutdown
      expect(port.write).toHaveBeenCalledTimes(2)
    }
  )

  it('ignores enumeration results and USB callbacks that arrive after shutdown', async () => {
    let finishEnumeration!: (ports: ReturnType<typeof portInfo>[]) => void
    mocks.list.mockReturnValue(
      new Promise(resolve => {
        finishEnumeration = resolve
      })
    )
    await task('init', { config: {} })
    await sdk.kill()
    finishEnumeration([portInfo(), portInfo('/dev/cu.two')])
    mocks.usbHandlers.get('add')?.({})
    await vi.advanceTimersByTimeAsync(60000)

    expect(mocks.handles).toHaveLength(0)
    expect(mocks.list).toHaveBeenCalledTimes(1)
    expect(await task('getConnectedDevices')).toEqual([])
  })
})
