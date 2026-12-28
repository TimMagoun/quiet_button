import { consoleColors, digitFormat, makeConsoleColorMap } from './log'
import { MakeEventEmitter } from './MakeEventEmitter'

const currentThreadId = process.pid

type OnLog = (...args: Parameters<typeof console.log>) => void
const [onLog, emitLog] = MakeEventEmitter<OnLog>()

export { onLog }

export const MakeLogger = (namespace?: string) => {
  // const moduleName = 'device-controller' + (namespace ? `-${namespace}` : '')
  const prefix = `[${namespace}]:${currentThreadId}`
  const consoleColor = ConsoleColor.getConsoleColor(prefix)
  let lastConsoleLog = performance.now()
  const log = (...args: Parameters<typeof console.log>) => {
    const timeSince = performance.now() - lastConsoleLog
    lastConsoleLog = performance.now()
    const logArgs = [
      consoleColor,
      digitFormat(timeSince),
      prefix,
      `info:`,
      consoleColors.reset,
      ...args
    ]
    console.log(...logArgs)
    emitLog(prefix, `info:`, ...args)
  }

  log.error = (...args: Parameters<typeof console.error>) => {
    const timeSince = performance.now() - lastConsoleLog
    lastConsoleLog = performance.now()
    const logArgs = [
      consoleColor,
      digitFormat(timeSince),
      prefix,
      `error:`,
      consoleColors.reset,
      ...args
    ]
    console.error(...logArgs)
    emitLog(prefix, `error:`, ...args)
  }

  return log
}

const ConsoleColor = makeConsoleColorMap()
