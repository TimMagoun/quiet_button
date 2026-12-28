import { fork } from 'child_process'
import { EventEmitter } from 'events'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

import { MakeRunnerProcess } from '../MakeRunnerProcess'

vi.mock('child_process', () => ({ fork: vi.fn() }))

const children: any[] = []
beforeEach(() => {
  vi.useFakeTimers()
  vi.clearAllMocks()
  children.length = 0
  vi.mocked(fork).mockImplementation(() => {
    const child = new EventEmitter() as any
    child.pid = 1000 + children.length
    child.send = vi.fn()
    child.kill = vi.fn()
    children.push(child)
    return child
  })
})
afterEach(() => {
  vi.clearAllTimers()
  vi.useRealTimers()
})
const initialize = (runner: ReturnType<typeof MakeRunnerProcess>, config = {}) =>
  runner.sendToRunner({ type: 'init', payload: { config } })
const sent = (index = 0) => children[index].send.mock.calls.map((call: any[]) => call[0])

describe('runner lifecycle', () => {
  it('does not fork on import, status reads, or pre-init state changes', async () => {
    const runner = MakeRunnerProcess('test')
    await expect(runner.sendToRunner({ type: 'getConnectedDevices' })).resolves.toEqual([])
    await runner.sendToRunner({ type: 'changeState', payload: { state: 'muted' } })
    expect(fork).not.toHaveBeenCalled()
    expect(runner.getDebugState().active).toBe(false)
    await initialize(runner)
    expect(fork).toHaveBeenCalledTimes(1)
    expect(sent().map((m: any) => m.type)).toEqual(['init', 'changeState'])
  })
  it('caches config and the latest states until discovery finds hardware', async () => {
    const runner = MakeRunnerProcess('test')
    runner.setRequired(false)
    await initialize(runner, { states: { muted: { color: 'red' } } })
    await runner.sendToRunner({
      type: 'updateStateConfig',
      payload: { config: { states: { muted: { effect: 'dim' } } } }
    })
    await runner.sendToRunner({
      type: 'changeState',
      payload: { state: 'muted', ledGroup: 'bottom' }
    })
    await runner.sendToRunner({
      type: 'changeState',
      payload: { state: 'unmuted', ledGroup: 'bottom' }
    })
    await runner.sendToRunner({
      type: 'changeState',
      payload: { state: 'CAMERA_OFF', ledGroup: 'top' }
    })
    expect(fork).not.toHaveBeenCalled()
    runner.setRequired(true)
    expect(sent()).toEqual([
      { type: 'init', payload: { config: { states: { muted: { color: 'red', effect: 'dim' } } } } },
      { type: 'changeState', payload: { state: 'unmuted', ledGroup: 'bottom' } },
      { type: 'changeState', payload: { state: 'CAMERA_OFF', ledGroup: 'top' } }
    ])
  })
  it('never starts a disabled reserved runner, including recovery and commands', async () => {
    const runner = MakeRunnerProcess('reserved', true)
    runner.setRequired(true)
    await initialize(runner)
    await runner.sendToRunner({ type: 'resume' })
    await runner.sendToRunner({ type: 'restartDevice' })
    runner.restartRunnerProcess()
    runner.simulateCrash()
    expect(fork).not.toHaveBeenCalled()
  })
  it('stops after one minute without extending cooldown on repeated absent snapshots', async () => {
    const runner = MakeRunnerProcess('test')
    await initialize(runner)
    runner.setRequired(false)
    vi.advanceTimersByTime(30_000)
    runner.setRequired(false)
    await expect(runner.sendToRunner({ type: 'getConnectedDevices' })).resolves.toEqual([])
    vi.advanceTimersByTime(29_999)
    expect(sent().some((m: any) => m.type === 'kill')).toBe(false)
    vi.advanceTimersByTime(1)
    expect(sent().at(-1)).toEqual({ type: 'kill' })
    children[0].emit('exit', 0, null)
    expect(runner.getDebugState().active).toBe(false)
    expect(fork).toHaveBeenCalledTimes(1)
  })
  it('reuses the process if a device reconnects during cooldown', async () => {
    const runner = MakeRunnerProcess('test')
    await initialize(runner)
    runner.setRequired(false)
    vi.advanceTimersByTime(59_000)
    runner.setRequired(true)
    vi.advanceTimersByTime(5000)
    expect(fork).toHaveBeenCalledTimes(1)
    expect(sent().some((m: any) => m.type === 'kill')).toBe(false)
  })
  it('serializes a reconnect during shutdown and ignores messages from the old process', async () => {
    const runner = MakeRunnerProcess('test')
    await initialize(runner)
    runner.setRequired(false, 0)
    runner.setRequired(true)
    expect(fork).toHaveBeenCalledTimes(1)
    const events = vi.fn()
    runner.onMessage(events)
    children[0].emit('exit', 0, null)
    expect(fork).toHaveBeenCalledTimes(2)
    events.mockClear()
    children[0].emit('message', { type: 'event', event: 'PRESS_START' })
    children[0].emit('exit', 1, null)
    expect(events).not.toHaveBeenCalled()
    expect(runner.getDebugState().runnerPid).toBe(1001)
  })
  it('replays changes made during cooldown when reusing a runner', async () => {
    const runner = MakeRunnerProcess('test')
    await initialize(runner)
    runner.setRequired(false)
    await runner.sendToRunner({ type: 'changeState', payload: { state: 'muted' } })
    runner.setRequired(true)
    expect(sent().at(-1)).toEqual({ type: 'changeState', payload: { state: 'muted' } })
  })
  it('forces shutdown after a hung graceful exit and drains pending requests', async () => {
    const runner = MakeRunnerProcess('test')
    await initialize(runner)
    const pending = runner.sendToRunner({ type: 'getConnectedDevices' })
    const shutdown = runner.kill()
    const completed = vi.fn()
    void shutdown.then(completed)
    await expect(pending).resolves.toBeNull()
    vi.advanceTimersByTime(2000)
    expect(children[0].kill).toHaveBeenCalledWith('SIGKILL')
    await Promise.resolve()
    expect(completed).not.toHaveBeenCalled()
    children[0].emit('exit', null, 'SIGKILL')
    await shutdown
    expect(completed).toHaveBeenCalledOnce()
    expect(fork).toHaveBeenCalledTimes(1)
  })
  it('shares repeated shutdown requests and waits for the child to exit', async () => {
    const runner = MakeRunnerProcess('test')
    await initialize(runner)
    const shutdown = runner.kill()
    expect(runner.kill()).toBe(shutdown)
    const completed = vi.fn()
    void shutdown.then(completed)
    await vi.advanceTimersByTimeAsync(500)
    expect(completed).not.toHaveBeenCalled()
    expect(sent().filter((message: any) => message.type === 'kill')).toHaveLength(1)
    children[0].emit('exit', 0, null)
    await shutdown
    expect(completed).toHaveBeenCalledOnce()
    expect(children[0].kill).not.toHaveBeenCalled()
    expect(fork).toHaveBeenCalledTimes(1)
  })
  it('completes shutdown immediately without an active child', async () => {
    const runner = MakeRunnerProcess('test')
    await expect(runner.kill()).resolves.toBeUndefined()
    await expect(runner.kill()).resolves.toBeUndefined()
    expect(fork).not.toHaveBeenCalled()
  })
  it('restarts required runners after a crash and drains pending requests', async () => {
    const runner = MakeRunnerProcess('test')
    await initialize(runner)
    const pending = runner.sendToRunner({ type: 'getConnectedDevices' })
    children[0].emit('exit', 1, null)
    await expect(pending).resolves.toBeNull()
    expect(fork).toHaveBeenCalledTimes(2)
    expect(sent(1)[0].type).toBe('init')
  })
  it('does not crash-restart a controller whose device disconnected', async () => {
    const runner = MakeRunnerProcess('test')
    await initialize(runner)
    runner.setRequired(false)
    children[0].emit('exit', 1, null)
    expect(fork).toHaveBeenCalledTimes(1)
  })
  it('keeps the retry limit despite repeated discovery snapshots and commands', async () => {
    const runner = MakeRunnerProcess('test')
    const crash = vi.fn()
    runner.onCrash(crash)
    await initialize(runner)
    for (let i = 0; i < 3; i++) children[i].emit('exit', 1, null)
    runner.setRequired(true)
    await initialize(runner)
    runner.restartRunnerProcess()
    expect(fork).toHaveBeenCalledTimes(3)
    expect(crash).toHaveBeenLastCalledWith(expect.objectContaining({ finalCrash: true }))
    runner.setRequired(false)
    runner.setRequired(true)
    expect(fork).toHaveBeenCalledTimes(4)
  })
  it('only memory-restarts a currently required, running controller', async () => {
    const runner = MakeRunnerProcess('test')
    runner.restartRunnerProcess()
    expect(fork).not.toHaveBeenCalled()
    await initialize(runner)
    runner.restartRunnerProcess()
    children[0].emit('exit', 0, null)
    expect(fork).toHaveBeenCalledTimes(2)
    runner.setRequired(false)
    runner.restartRunnerProcess()
    expect(sent(1).some((m: any) => m.type === 'kill')).toBe(false)
  })
  it('cancels a queued memory restart on app shutdown', async () => {
    const runner = MakeRunnerProcess('test')
    await initialize(runner)
    runner.restartRunnerProcess()
    runner.kill()
    children[0].emit('exit', 0, null)
    expect(fork).toHaveBeenCalledTimes(1)
  })
})
