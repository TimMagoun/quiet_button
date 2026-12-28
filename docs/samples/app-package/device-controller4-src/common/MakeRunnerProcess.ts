import { fork } from 'child_process'
import { randomUUID } from 'crypto'
import merge from 'deepmerge'
import path from 'path'

import { FromRunnerMessage, OnCrash, RunnerProcess } from '../types'
import { MakeEventEmitter } from './MakeEventEmitter'
import { MakeLogger } from './MakeLogger'
import { MakeTaskResolver } from './MakeTaskResolver'
import { noop } from './misc'

type OnMessage = (message: FromRunnerMessage, resolve: <T>(result: T) => void) => void
const MAX_RETRIES = 2
const RETRY_INTERVAL = 5000
const DISCONNECT_COOLDOWN_MS = 60_000

// Importing a controller must not spawn a process. Standalone SDK users start
// on init; the app sets required=false first and lets shared discovery own it.
export const MakeRunnerProcess = (filename: string, disabled = false) => {
  const log = MakeLogger(`${filename}-mainThread`)
  let child: RunnerProcess | null = null
  let required = !disabled
  let stopped = false
  let stopping = false
  let stopPromise: Promise<void> | null = null
  let resolveStop: (() => void) | null = null
  let retries = 0
  let crashes = 0
  let startedAt = 0
  let rssBytes: number | null = null
  let cooldown: NodeJS.Timeout | null = null
  let killTimeout: NodeJS.Timeout | null = null
  let initialized = false
  let config: any = {}
  let suspended = false
  const states = new Map<string, FromRunnerMessage>()
  const [onMessage, emitMessage] = MakeEventEmitter<OnMessage>()
  const [onCrash, emitCrash] = MakeEventEmitter<OnCrash>()
  const { resolveTask, registerTask, clearPendingTasks } = MakeTaskResolver()

  const cancelCooldown = () => {
    if (cooldown) clearTimeout(cooldown)
    cooldown = null
  }
  const send = (message: FromRunnerMessage) => {
    const current = child
    if (!current || stopping) return
    try {
      current.send(message, error => {
        if (error && child === current) clearPendingTasks()
      })
    } catch (error) {
      clearPendingTasks()
      log('runner IPC failed', error)
    }
  }
  const start = () => {
    if (child || !required || disabled || stopped || !initialized) return
    // @ts-ignore - process.pkg is supplied by pkg for standalone builds.
    const runnerPath = process.pkg
      ? path.join(__dirname, `dist/${filename}.js`)
      : path.join(__dirname, `${filename}.js`)
    const current = fork(runnerPath)
    child = current
    startedAt = Date.now()
    rssBytes = null
    current.on('message', (message: FromRunnerMessage) => {
      if (child !== current || stopping) return
      if (message.type === 'memoryUsage') {
        rssBytes = message.rssBytes
        return
      }
      emitMessage(message, result => resolveTask(message.taskId, result))
    })
    current.on('error', error => {
      log('runner error', error)
      if (child === current) clearPendingTasks()
    })
    current.on('exit', (code, signal) => {
      if (child !== current) return
      child = null
      rssBytes = null
      if (killTimeout) clearTimeout(killTimeout)
      killTimeout = null
      clearPendingTasks()
      const intentional = stopping
      stopping = false
      const finishedStopping = resolveStop
      resolveStop = null
      stopPromise = null
      finishedStopping?.()
      emitMessage(
        { type: 'event', event: 'DEVICE_CONNECTION_CHANGE', meta: { connectedDevices: [] } },
        noop
      )
      if (intentional) {
        start() // A reconnect/restart requested while exiting is serialized here.
        return
      }
      if (!required || disabled) return
      if ([0, 143, 130].includes(code) || ['SIGTERM', 'SIGINT', 'SIGHUP'].includes(signal)) return
      crashes++
      retries = Date.now() - startedAt < RETRY_INTERVAL ? retries + 1 : 1
      stopped = retries > MAX_RETRIES
      emitCrash({
        code,
        signal,
        module: `${process.env.device_controller_MODULE_NAME}-${filename}`,
        finalCrash: stopped,
        crashNumber: crashes
      })
      start()
    })
    // The parent owns the latest desired configuration, including changes made
    // while absent. Do not restore an older child 'persist' snapshot over it.
    send({ type: 'init', payload: { config } })
    states.forEach(message => send(message))
    if (suspended) send({ type: 'suspend' })
  }
  const stop = (): Promise<void> => {
    cancelCooldown()
    if (stopPromise) return stopPromise
    if (!child) return Promise.resolve()
    const current = child
    stopping = true
    const completion = new Promise<void>(resolve => {
      resolveStop = resolve
    })
    stopPromise = completion
    clearPendingTasks()
    try {
      current.send({ type: 'kill' }, () => {})
    } catch {
      current.kill()
    }
    // Native code can hang. Bound graceful shutdown on every platform.
    killTimeout = setTimeout(() => {
      if (child === current) current.kill('SIGKILL')
    }, 2000)
    killTimeout.unref()
    return completion
  }
  const setRequired = (value: boolean, cooldownMs = DISCONNECT_COOLDOWN_MS) => {
    const next = value && !disabled
    const wasRequired = required
    if (next && !required) {
      stopped = false
      retries = 0
    }
    required = next
    if (required) {
      cancelCooldown()
      if (!wasRequired && child && !stopping) {
        send({ type: 'updateStateConfig', payload: { config } })
        send({ type: suspended ? 'suspend' : 'resume' })
        states.forEach(message => send(message))
      }
      start()
    } else if (child && !cooldown && !stopping) {
      if (cooldownMs === 0) stop()
      else {
        cooldown = setTimeout(stop, cooldownMs)
        cooldown.unref()
      }
    }
  }
  const sendToRunner = <T>(message: FromRunnerMessage): Promise<T> => {
    const { type, payload } = message
    const remembersState = [
      'init',
      'updateStateConfig',
      'changeState',
      'suspend',
      'resume'
    ].includes(type)
    if (type === 'init') {
      initialized = true
      config = merge(config, payload.config)
    }
    if (type === 'updateStateConfig') config = merge(config, payload.config)
    if (type === 'changeState') states.set(payload.ledGroup || 'default', message)
    if (type === 'suspend') suspended = true
    if (type === 'resume') suspended = false
    const wasRunning = child !== null
    if (type === 'init') start()
    if (!required || disabled || stopping || !child || (!wasRunning && remembersState)) {
      return Promise.resolve(
        (type === 'getConnectedDevices' ? [] : remembersState && !disabled) as T
      )
    }
    const taskId = randomUUID()
    const promise = registerTask<T>(taskId)
    send({ ...message, taskId })
    return promise
  }
  const kill = () => {
    required = false
    cancelCooldown()
    return stop()
  }
  const restartRunnerProcess = () => {
    // Memory recovery must never wake an absent or reserved controller.
    if (!required || disabled || !child) return
    stopped = false
    retries = 0
    stop()
  }
  return {
    sendToRunner,
    onMessage,
    onCrash,
    setRequired,
    kill,
    restartRunnerProcess,
    simulateCrash: () => send({ type: 'simulateCrash' }),
    getDebugState: () => ({
      name: filename,
      active: child !== null,
      required,
      disabled,
      runnerPid: child?.pid ?? null,
      rssBytes
    })
  }
}
