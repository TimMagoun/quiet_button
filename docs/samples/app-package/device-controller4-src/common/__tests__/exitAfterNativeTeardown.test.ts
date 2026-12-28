import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

const load = async () => {
  vi.resetModules()
  return import('../exitAfterNativeTeardown')
}

describe('exitAfterNativeTeardown', () => {
  beforeEach(() => vi.useFakeTimers())
  afterEach(() => vi.useRealTimers())

  it('waits for native USB teardown before exiting on Linux', async () => {
    const { exitAfterNativeTeardown, NATIVE_TEARDOWN_GRACE_MS } = await load()
    const exit = vi.fn()
    exitAfterNativeTeardown(0, 'linux', exit)
    vi.advanceTimersByTime(NATIVE_TEARDOWN_GRACE_MS - 1)
    expect(exit).not.toHaveBeenCalled()
    vi.advanceTimersByTime(1)
    expect(exit).toHaveBeenCalledWith(0)
  })

  it.each(['darwin', 'win32'] as const)('exits immediately on %s', async platform => {
    const { exitAfterNativeTeardown } = await load()
    const exit = vi.fn()
    exitAfterNativeTeardown(0, platform, exit)
    expect(exit).toHaveBeenCalledWith(0)
  })

  it('exits once when kill and disconnect both arrive', async () => {
    const { exitAfterNativeTeardown } = await load()
    const exit = vi.fn()
    exitAfterNativeTeardown(0, 'linux', exit)
    exitAfterNativeTeardown(0, 'linux', exit)
    vi.runAllTimers()
    expect(exit).toHaveBeenCalledTimes(1)
  })
})
