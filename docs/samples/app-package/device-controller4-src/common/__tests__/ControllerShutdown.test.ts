import { fork } from 'child_process'
import { EventEmitter } from 'events'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

vi.mock('child_process', () => ({ fork: vi.fn() }))

const children: Array<
  EventEmitter & { pid: number; send: ReturnType<typeof vi.fn>; kill: ReturnType<typeof vi.fn> }
> = []

beforeEach(() => {
  vi.useFakeTimers()
  vi.resetModules()
  vi.clearAllMocks()
  children.length = 0
  vi.mocked(fork).mockImplementation(() => {
    const child = Object.assign(new EventEmitter(), {
      pid: 1000 + children.length,
      send: vi.fn(),
      kill: vi.fn()
    })
    children.push(child)
    return (child as unknown) as ReturnType<typeof fork>
  })
})

afterEach(() => {
  vi.clearAllTimers()
  vi.useRealTimers()
})

const controllers = [
  {
    name: 'controller1',
    load: () => import('../../../../device-controller/src/index'),
    runners: 2
  },
  {
    name: 'controller2',
    load: () => import('../../../../device-controller2/src/index'),
    runners: 1
  },
  {
    name: 'controller3',
    load: () => import('../../../../device-controller3/src/index'),
    runners: 1
  },
  { name: 'controller4', load: () => import('../../index'), runners: 1 }
]

describe('public controller shutdown', () => {
  it.each(controllers)(
    '$name awaits every runner exit through its exported API',
    async ({ load, runners }) => {
      const controller = (await load()).default
      await controller.MuteMeOriginalsSDK.init({} as never)
      await controller.MuteMeClickSDK.init({} as never)
      expect(children).toHaveLength(runners)

      let completed = false
      const first = controller.kill().then(() => {
        completed = true
      })
      const repeated = controller.kill()
      for (const child of children) {
        expect(child.send.mock.calls.filter(([message]) => message.type === 'kill')).toHaveLength(1)
      }

      for (const child of children) {
        await Promise.resolve()
        expect(completed).toBe(false)
        child.emit('exit', 0, null)
      }
      await Promise.all([first, repeated])
      expect(completed).toBe(true)
      expect(controller.getDebugState().active).toBe(false)
      await vi.advanceTimersByTimeAsync(2000)
      expect(fork).toHaveBeenCalledTimes(runners)
      children.forEach(child => expect(child.kill).not.toHaveBeenCalled())
    }
  )
})
