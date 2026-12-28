import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

const mocks = vi.hoisted(() => ({
  kill: vi.fn(),
  handleTask: vi.fn(),
  onEvent: vi.fn(),
  onPersist: vi.fn()
}))

vi.mock('../sdk', () => ({ default: mocks }))
vi.mock('../../../common/MakeLogger', () => ({
  MakeLogger: () => Object.assign(vi.fn(), { error: vi.fn() })
}))

describe.each(['darwin', 'win32', 'linux'] as const)('muteSync runner shutdown on %s', platform => {
  const handlers = new Map<string, (...args: unknown[]) => unknown>()
  const send = vi.fn()
  let finishCleanup: () => void
  let sendDescriptor: PropertyDescriptor | undefined
  let connectedDescriptor: PropertyDescriptor | undefined
  let platformDescriptor: PropertyDescriptor

  // Use the real exitAfterNativeTeardown helper, so the runner must both await
  // serial cleanup and preserve the additional Linux USB teardown window.
  const expectNativeExit = async (code: number, remainingGraceMs = 250) => {
    // Flush the SDK promise without firing timers: macOS/Windows exit in this
    // continuation, while Linux must still keep its grace timer pending.
    await Promise.resolve()
    if (platform === 'linux') {
      expect(process.exit).not.toHaveBeenCalled()
      await vi.advanceTimersByTimeAsync(remainingGraceMs - 1)
      expect(process.exit).not.toHaveBeenCalled()
      await vi.advanceTimersByTimeAsync(1)
    }
    expect(process.exit).toHaveBeenCalledExactlyOnceWith(code)
  }

  beforeEach(async () => {
    vi.useFakeTimers()
    vi.resetModules()
    vi.clearAllMocks()
    handlers.clear()
    mocks.kill.mockImplementation(() => new Promise<void>(resolve => (finishCleanup = resolve)))
    vi.spyOn(process, 'exit').mockImplementation(() => undefined as never)
    vi.spyOn(process, 'on').mockImplementation((event, handler) => {
      handlers.set(event as string, handler)
      return process
    })
    sendDescriptor = Object.getOwnPropertyDescriptor(process, 'send')
    connectedDescriptor = Object.getOwnPropertyDescriptor(process, 'connected')
    platformDescriptor = Object.getOwnPropertyDescriptor(process, 'platform')
    Object.defineProperty(process, 'send', { configurable: true, value: send })
    Object.defineProperty(process, 'connected', { configurable: true, value: true })
    Object.defineProperty(process, 'platform', { configurable: true, value: platform })
    await import('../runner')
    send.mockClear()
  })

  afterEach(() => {
    vi.clearAllTimers()
    vi.useRealTimers()
    vi.restoreAllMocks()
    if (sendDescriptor) Object.defineProperty(process, 'send', sendDescriptor)
    else delete process.send
    if (connectedDescriptor) Object.defineProperty(process, 'connected', connectedDescriptor)
    else delete process.connected
    Object.defineProperty(process, 'platform', platformDescriptor)
  })

  it('waits for LED-off and serial cleanup before exiting on a kill request', async () => {
    handlers.get('message')({ type: 'kill' })
    expect(mocks.kill).toHaveBeenCalledTimes(1)
    expect(process.exit).not.toHaveBeenCalled()
    await vi.advanceTimersByTimeAsync(863)
    expect(process.exit).not.toHaveBeenCalled()
    finishCleanup()
    await expectNativeExit(0)
    await vi.advanceTimersByTimeAsync(2000)
    expect(process.exit).toHaveBeenCalledTimes(1)
  })

  it.each(['disconnect', 'SIGTERM', 'SIGINT'])('waits for cleanup after %s', async event => {
    const shutdown = handlers.get(event)()
    expect(process.exit).not.toHaveBeenCalled()
    finishCleanup()
    await shutdown
    await expectNativeExit(0)
  })

  it('ignores duplicate shutdowns and queued tasks while closing devices', async () => {
    handlers.get('message')({ type: 'kill' })
    handlers.get('disconnect')()
    handlers.get('SIGTERM')()
    handlers.get('message')({ type: 'resume' })
    expect(mocks.kill).toHaveBeenCalledTimes(1)
    expect(mocks.handleTask).not.toHaveBeenCalled()
    finishCleanup()
    await vi.advanceTimersByTimeAsync(0)
    if (platform === 'linux') await vi.advanceTimersByTimeAsync(100)
    // Linux remains alive during the native teardown grace. A second request
    // must not rerun SDK cleanup, restart that timer, or accept queued work.
    handlers.get('message')({ type: 'kill' })
    handlers.get('disconnect')()
    handlers.get('SIGINT')()
    handlers.get('message')({ type: 'resume' })
    expect(mocks.kill).toHaveBeenCalledTimes(1)
    expect(mocks.handleTask).not.toHaveBeenCalled()
    await expectNativeExit(0, 150)
  })

  it('suppresses events, persistence, and late task replies during shutdown', async () => {
    handlers.get('message')({ type: 'getConnectedDevices', taskId: 'pending' })
    const reply = mocks.handleTask.mock.calls[0][1]
    handlers.get('message')({ type: 'kill' })
    mocks.onEvent.mock.calls[0][0]('DEVICE_CONNECTION_CHANGE', { connectedDevices: [] })
    mocks.onPersist.mock.calls[0][0]({})
    reply([])
    expect(send).not.toHaveBeenCalled()
    finishCleanup()
    await vi.advanceTimersByTimeAsync(0)
    mocks.onEvent.mock.calls[0][0]('DEVICE_CONNECTION_CHANGE', { connectedDevices: [] })
    mocks.onPersist.mock.calls[0][0]({})
    reply([])
    expect(send).not.toHaveBeenCalled()
    await expectNativeExit(0)
  })

  it('does not send IPC messages after the parent connection closes', () => {
    Object.defineProperty(process, 'connected', { configurable: true, value: false })
    mocks.onEvent.mock.calls[0][0]('DEVICE_CONNECTION_CHANGE', { connectedDevices: [] })
    mocks.onPersist.mock.calls[0][0]({})
    expect(send).not.toHaveBeenCalled()
  })

  it('bounds cleanup when the parent disconnects and the serial port hangs', async () => {
    handlers.get('disconnect')()
    await vi.advanceTimersByTimeAsync(1999)
    expect(process.exit).not.toHaveBeenCalled()
    await vi.advanceTimersByTimeAsync(1)
    expect(process.exit).toHaveBeenCalledExactlyOnceWith(1)
    await vi.advanceTimersByTimeAsync(1000)
    expect(process.exit).toHaveBeenCalledExactlyOnceWith(1)
  })

  it('exits with an error if device cleanup rejects', async () => {
    mocks.kill.mockRejectedValueOnce(new Error('port failure'))
    await handlers.get('disconnect')()
    await expectNativeExit(1)
    await vi.advanceTimersByTimeAsync(2000)
    expect(process.exit).toHaveBeenCalledExactlyOnceWith(1)
  })
})
