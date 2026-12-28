import { exitAfterNativeTeardown } from '../../common/exitAfterNativeTeardown'
import { MakeLogger } from '../../common/MakeLogger'
import { ToRunnerMessage } from '../../types'
import MuteMeOriginalsSDK from './sdk'

const log = MakeLogger('click-runner')

process.on('message', (message: ToRunnerMessage) => {
  const { type, taskId, payload } = message
  if (type === 'simulateCrash') {
    log(`recieved task ${type}`, { payload })
    // crash this thread
    process.exit(1)
  } else if (type === 'kill') {
    log(`recieved task ${type}`)
    MuteMeOriginalsSDK.kill()
    exitAfterNativeTeardown(0)
  } else {
    MuteMeOriginalsSDK.handleTask(message, result => {
      process.send({ type, result, taskId })
    })
  }
})

MuteMeOriginalsSDK.onEvent((event, meta) => {
  process.send({ type: 'event', event, meta })
})

MuteMeOriginalsSDK.onPersist(data => {
  process.send({ type: 'persist', data })
})

// Do not leave hardware handles alive after the parent app exits or crashes.
process.on('disconnect', () => {
  MuteMeOriginalsSDK.kill()
  exitAfterNativeTeardown(0)
})

process.on('exit', () => {
  log('process exiting...')
  MuteMeOriginalsSDK.kill()
  log('process exiting... done')
})

const MEMORY_REPORT_INTERVAL_MS = 30000
const reportMemoryUsage = () => {
  if (typeof process.send !== 'function') return
  try {
    process.send({ type: 'memoryUsage', rssBytes: process.memoryUsage.rss() })
  } catch {
    // ignore: IPC channel may already be closed
  }
}
reportMemoryUsage()
setInterval(reportMemoryUsage, MEMORY_REPORT_INTERVAL_MS).unref()
