import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

const mocks = vi.hoisted(() => ({
  devices: vi.fn(),
  open: vi.fn(),
  setup: vi.fn(),
  handlers: new Map<string, (...args: any[]) => any>(),
  handles: [] as any[]
}))

vi.mock('node-hid', () => ({
  devices: mocks.devices,
  HID: class {
    path: string
    listeners = new Map<string, (...args: any[]) => any>()
    close = vi.fn()
    write = vi.fn()
    setNonBlocking = mocks.setup
    removeAllListeners = vi.fn(() => this.listeners.clear())
    on(event: string, callback: (...args: any[]) => any) {
      this.listeners.set(event, callback)
      return this
    }
    constructor(path: string) {
      mocks.open(path)
      this.path = path
      mocks.handles.push(this)
    }
  }
}))
vi.mock('usb-detection', () => ({
  startMonitoring: vi.fn(),
  stopMonitoring: vi.fn(),
  on: (event: string, callback: (...args: any[]) => any) => mocks.handlers.set(event, callback)
}))
vi.mock('../MakeLogger', () => ({
  MakeLogger: () => Object.assign(vi.fn(), { error: vi.fn() })
}))
vi.mock('../sleep', () => ({
  sleep: (ms: number) => new Promise(resolve => setTimeout(resolve, ms)),
  randomSleep: () => new Promise(resolve => setTimeout(resolve, 500))
}))

const variants = [{ name: 'Click', vendorId: 13827, productId: 8, product: 'MuteMe Click' }]

describe.each(variants)('$name Windows HID recovery', variant => {
  let sdk: any
  const device = (path = 'one') => ({
    vendorId: variant.vendorId,
    productId: variant.productId,
    product: variant.product,
    path,
    release: 0x1904,
    serialNumber: path
  })
  const task = (type: string, payload?: any) => {
    let result: any
    sdk.handleTask({ type, payload }, (value: any) => {
      result = value
    })
    return result
  }
  const add = () => mocks.handlers.get(`add:${variant.vendorId}:${variant.productId}`)?.()
  const connected = () => task('getConnectedDevices')

  beforeEach(async () => {
    vi.useFakeTimers()
    vi.resetModules()
    vi.spyOn(process, 'platform', 'get').mockReturnValue('win32')
    mocks.devices.mockReset().mockReturnValue([])
    mocks.open.mockReset()
    mocks.setup.mockReset()
    mocks.handles.length = 0
    mocks.handlers.clear()
    sdk =
      variant.name === 'Click' ? (await import('../../sdks/MuteMeClick/sdk')).default : undefined
  })

  afterEach(async () => {
    sdk?.kill()
    await vi.advanceTimersByTimeAsync(2000)
    vi.clearAllTimers()
    vi.useRealTimers()
    vi.restoreAllMocks()
  })

  it('recovers a plug event received during the initial connection attempt', async () => {
    task('init', { config: {} })
    await vi.advanceTimersByTimeAsync(100)
    mocks.devices.mockReturnValue([device()])
    void add()
    await vi.advanceTimersByTimeAsync(5000)
    expect(connected()).toHaveLength(1)
    expect(mocks.open).toHaveBeenCalledTimes(1)
  })

  it('retries a temporary HID open failure without another USB event', async () => {
    mocks.devices.mockReturnValue([device()])
    mocks.open.mockImplementationOnce(() => {
      throw new Error('not ready')
    })
    task('init', { config: {} })
    await vi.advanceTimersByTimeAsync(5000)
    expect(connected()).toHaveLength(1)
    expect(mocks.open).toHaveBeenCalledTimes(2)
  })

  it('closes a handle whose setup fails before retrying', async () => {
    mocks.devices.mockReturnValue([device()])
    mocks.setup.mockImplementationOnce(() => {
      throw new Error('setup failed')
    })
    task('init', { config: {} })
    await vi.advanceTimersByTimeAsync(5000)
    expect(connected()).toHaveLength(1)
    expect(mocks.open).toHaveBeenCalledTimes(2)
    expect(mocks.handles[0].close).toHaveBeenCalledTimes(1)
  })

  it('recovers from an enumeration error', async () => {
    mocks.devices
      .mockImplementationOnce(() => {
        throw new Error('enumeration unavailable')
      })
      .mockReturnValue([device()])
    task('init', { config: {} })
    await vi.advanceTimersByTimeAsync(5000)
    expect(connected()).toHaveLength(1)
  })

  it('finds a late second device without closing or reopening the first', async () => {
    mocks.devices.mockReturnValue([device()])
    task('init', { config: {} })
    await vi.advanceTimersByTimeAsync(3000)
    const firstHandle = mocks.handles[0]
    mocks.devices.mockReturnValue([device(), device('two')])
    await vi.advanceTimersByTimeAsync(30000)
    expect(connected()).toHaveLength(2)
    expect(mocks.open).toHaveBeenCalledTimes(2)
    expect(firstHandle.close).not.toHaveBeenCalled()
  })

  it('stops scanning when the bounded window ends, even with no devices', async () => {
    task('init', { config: {} })
    await vi.advanceTimersByTimeAsync(60000)
    expect(mocks.devices).toHaveBeenCalledTimes(5)
    await vi.advanceTimersByTimeAsync(300000)
    expect(mocks.devices).toHaveBeenCalledTimes(5)
    expect(connected()).toHaveLength(0)
  })

  it('stops retrying a persistent open failure', async () => {
    mocks.devices.mockReturnValue([device()])
    mocks.open.mockImplementation(() => {
      throw new Error('busy')
    })
    task('init', { config: {} })
    await vi.advanceTimersByTimeAsync(60000)
    expect(mocks.open).toHaveBeenCalledTimes(5)
    await vi.advanceTimersByTimeAsync(300000)
    expect(mocks.open).toHaveBeenCalledTimes(5)
  })

  it('does not reconnect a healthy device during or after recovery', async () => {
    mocks.devices.mockReturnValue([device()])
    task('init', { config: {} })
    await vi.advanceTimersByTimeAsync(60000)
    expect(mocks.open).toHaveBeenCalledTimes(1)
    expect(mocks.handles[0].close).not.toHaveBeenCalled()
    const scans = mocks.devices.mock.calls.length
    await vi.advanceTimersByTimeAsync(60000)
    expect(mocks.devices).toHaveBeenCalledTimes(scans)
  })

  it('replaces only a failed handle, preserving another healthy device', async () => {
    mocks.devices.mockReturnValue([device(), device('two')])
    task('init', { config: {} })
    await vi.advanceTimersByTimeAsync(60000)
    const [failed, healthy] = mocks.handles
    failed.listeners.get('error')(new Error('read failed'))
    await vi.advanceTimersByTimeAsync(5000)
    expect(connected()).toHaveLength(2)
    expect(failed.close).toHaveBeenCalledTimes(1)
    expect(healthy.close).not.toHaveBeenCalled()
    expect(mocks.open).toHaveBeenCalledTimes(3)
  })

  it('recovers after unplugging and replugging with a different HID path', async () => {
    mocks.devices.mockReturnValue([device()])
    task('init', { config: {} })
    await vi.advanceTimersByTimeAsync(60000)
    mocks.devices.mockReturnValue([])
    mocks.handles[0].listeners.get('error')(new Error('unplugged'))
    await vi.advanceTimersByTimeAsync(60000)
    expect(connected()).toHaveLength(0)
    mocks.devices.mockReturnValue([device('new-path')])
    void add()
    await vi.advanceTimersByTimeAsync(5000)
    expect(connected()).toHaveLength(1)
    expect(mocks.open).toHaveBeenLastCalledWith('new-path')
  })

  it('cancels recovery while suspended and retries late enumeration on resume', async () => {
    task('init', { config: {} })
    task('suspend')
    await vi.advanceTimersByTimeAsync(60000)
    const scans = mocks.devices.mock.calls.length
    void add()
    await vi.advanceTimersByTimeAsync(1000)
    expect(mocks.devices).toHaveBeenCalledTimes(scans)
    task('resume')
    await vi.advanceTimersByTimeAsync(2500)
    mocks.devices.mockReturnValue([device()])
    await vi.advanceTimersByTimeAsync(30000)
    expect(connected()).toHaveLength(1)
  })

  it('ignores a delayed USB callback after suspension', async () => {
    task('init', { config: {} })
    void add()
    task('suspend')
    await vi.advanceTimersByTimeAsync(60000)
    expect(mocks.devices).toHaveBeenCalledTimes(1)
    expect(connected()).toHaveLength(0)
  })

  it('does not publish or leak handles when killed during connection', async () => {
    mocks.devices.mockReturnValue([device()])
    task('init', { config: {} })
    sdk.kill()
    await vi.advanceTimersByTimeAsync(60000)
    expect(connected()).toHaveLength(0)
    expect(mocks.handles[0].close).toHaveBeenCalledTimes(1)
    expect(mocks.devices).toHaveBeenCalledTimes(1)
    void add()
    await vi.advanceTimersByTimeAsync(5000)
    expect(mocks.devices).toHaveBeenCalledTimes(1)
  })

  it('can resume immediately after canceling an in-flight connection', async () => {
    mocks.devices.mockReturnValue([device()])
    task('init', { config: {} })
    task('suspend')
    task('resume')
    await vi.advanceTimersByTimeAsync(30000)
    expect(connected()).toHaveLength(1)
    expect(mocks.handles[0].close).toHaveBeenCalledTimes(1)
    expect(mocks.open).toHaveBeenCalledTimes(2)
  })

  it.each(['darwin', 'linux'] as const)('retains periodic reconciliation on %s', async platform => {
    vi.spyOn(process, 'platform', 'get').mockReturnValue(platform)
    task('init', { config: {} })
    await vi.advanceTimersByTimeAsync(60000)
    const scans = mocks.devices.mock.calls.length
    await vi.advanceTimersByTimeAsync(60000)
    expect(mocks.devices.mock.calls.length).toBeGreaterThan(scans)
  })
})
