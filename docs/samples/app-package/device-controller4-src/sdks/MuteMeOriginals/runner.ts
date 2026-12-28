import { exitAfterNativeTeardown } from '../../common/exitAfterNativeTeardown'
import { MakeLogger } from '../../common/MakeLogger'
import { FromRunnerMessage, ToRunnerMessage } from '../../types'
import MuteMeOriginalsSDK from './sdk'

const log = MakeLogger('originals-runner')
let shuttingDown = false

const sendToParent = (message: FromRunnerMessage) => {
  if (shuttingDown || !process.connected || typeof process.send !== 'function') return
  try {
    process.send(message, (error: Error | null) => {
      if (error && !shuttingDown) log.error('Unable to send runner message:', error)
    })
  } catch (error) {
    if (!shuttingDown) log.error('Unable to send runner message:', error)
  }
}

const shutdown = async () => {
  if (shuttingDown) return
  shuttingDown = true
  // The parent also has a watchdog, but cannot enforce it after disconnecting.
  const timeout = setTimeout(() => process.exit(1), 2000)
  let exitCode = 0
  try {
    await MuteMeOriginalsSDK.kill()
  } catch (error) {
    exitCode = 1
    log.error('Unable to finish device shutdown:', error)
  } finally {
    clearTimeout(timeout)
    exitAfterNativeTeardown(exitCode)
  }
}

process.on('message', (message: ToRunnerMessage) => {
  if (shuttingDown) return
  const { type, taskId, payload } = message
  if (type === 'simulateCrash') {
    log(`recieved task ${type}`, { payload })
    // crash this thread
    process.exit(1)
  } else if (type === 'kill') {
    log(`recieved task ${type}`)
    void shutdown()
  } else {
    MuteMeOriginalsSDK.handleTask(message, result => {
      sendToParent({ type, result, taskId })
    })
  }
})

MuteMeOriginalsSDK.onEvent((event, meta) => {
  sendToParent({ type: 'event', event, meta })
})

MuteMeOriginalsSDK.onPersist(data => {
  sendToParent({ type: 'persist', data })
})

// Do not leave hardware handles alive after the parent app exits or crashes.
process.on('disconnect', shutdown)
process.on('SIGTERM', shutdown)
process.on('SIGINT', shutdown)

process.on('exit', () => {
  log('process exiting...')
})

const MEMORY_REPORT_INTERVAL_MS = 30000
const reportMemoryUsage = () => {
  sendToParent({ type: 'memoryUsage', rssBytes: process.memoryUsage.rss() })
}
reportMemoryUsage()
setInterval(reportMemoryUsage, MEMORY_REPORT_INTERVAL_MS).unref()
