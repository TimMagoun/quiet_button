import type { fork } from 'child_process'
import type { randomUUID } from 'crypto'

export type DeepPartial<T> = T extends object
  ? {
      [P in keyof T]?: DeepPartial<T[P]>
    }
  : T

export type CurrentConst<T> = { current: T }

export type RunnerProcess = ReturnType<typeof fork>

export type ButtonPressEvent =
  | 'PRESS_START'
  | 'PRESS_END'
  | 'LONG_PRESS_START'
  | 'LONG_PRESS_END'
  | 'LONG_PRESS_CANCEL'
  | 'DOUBLE_PRESS_START'
  | 'DOUBLE_PRESS_END'

export type Noop = () => void

export type CrashInfo = {
  code: number
  signal: string
  module: string
  finalCrash: boolean
  crashNumber: number
}

export type OnCrash = (crashInfo: CrashInfo) => void | Noop

export type TaskId = ReturnType<typeof randomUUID>

export type FromRunnerMessage = {
  type?: string
  taskId?: TaskId
  [key: string]: any
}

export type ToRunnerMessage = {
  type: string
  taskId: TaskId
  payload?: any
}

export type ReportCrashOpts = {
  code: number
  signal: string
  finalCrash?: boolean
}

export type StateId = string | number

export type Color = 'red' | 'green' | 'blue' | 'yellow' | 'cyan' | 'purple' | 'white' | 'noColor'

export type Effect = 'bright' | 'dim' | 'slowPulse' | 'fastPulse' | 'off'

export type EffectWithOptions<TEffect = Effect> = TEffect extends 'bright'
  ? { effect: 'bright'; color: Color }
  : TEffect extends 'dim'
  ? { effect: 'dim'; color: Color }
  : TEffect extends 'slowPulse'
  ? { effect: 'slowPulse'; color: Color }
  : TEffect extends 'fastPulse'
  ? { effect: 'fastPulse'; color: Color }
  : TEffect extends 'off'
  ? { effect: 'off' }
  : never

export type ClickEffect =
  | 'bright'
  | 'dim'
  | 'slowPulse'
  | 'fastPulse'
  | 'pulse'
  | 'off'
  | 'bounce'
  | 'rainbow'
  | 'pulse'

export type ClickEffectWithOptions<TEffect = ClickEffect> = TEffect extends 'bright'
  ? { effect: 'bright'; hexColor: string }
  : TEffect extends 'dim'
  ? { effect: 'dim'; hexColor: string }
  : TEffect extends 'slowPulse'
  ? { effect: 'slowPulse'; hexColor: string }
  : TEffect extends 'fastPulse'
  ? { effect: 'fastPulse'; hexColor: string }
  : TEffect extends 'off'
  ? { effect: 'off' }
  : TEffect extends 'bounce'
  ? { effect: 'bounce'; startColor: string; endColor: string; speed: number }
  : TEffect extends 'rainbow'
  ? { effect: 'rainbow'; speed: number }
  : TEffect extends 'pulse'
  ? { effect: 'pulse'; hexColor: string; speed: number }
  : never
