import { devices } from 'node-hid'
import { SerialPort } from 'serialport'
import * as usbDetect from 'usb-detection'

import { exitAfterNativeTeardown } from '../common/exitAfterNativeTeardown'
import { makeDiscoveryMonitor } from './monitor'

const send = (message: unknown) => {
  if (!process.connected) return
  try {
    process.send(message, () => {})
  } catch {
    /* Parent is exiting. */
  }
}
const monitor = makeDiscoveryMonitor({
  platform: process.platform,
  hidDevices: devices,
  serialPorts: () => SerialPort.list(),
  publish: runners => send({ type: 'requiredRunners', runners }),
  onError: error => console.error('[device-discovery]: enumeration failed', error)
})
let watching = false
const start = () => {
  if (!watching) {
    try {
      usbDetect.startMonitoring()
      watching = true
    } catch (error) {
      console.error(
        '[device-discovery]: USB notifications unavailable; using periodic discovery',
        error
      )
    }
  }
  monitor.resume(!watching)
}
usbDetect.on('change', () => monitor.rescan())
process.on('message', (message: { type: string; taskId?: string }) => {
  if (message.type === 'init' || message.type === 'resume') start()
  else if (message.type === 'rescan') monitor.rescan()
  else if (message.type === 'suspend') monitor.suspend()
  else if (message.type === 'kill') {
    stop()
    exitAfterNativeTeardown(0)
    return
  }
  send({ type: message.type, taskId: message.taskId, result: true })
})
const stop = () => {
  monitor.suspend()
  if (watching) usbDetect.stopMonitoring()
  watching = false
}
process.on('disconnect', () => {
  stop()
  exitAfterNativeTeardown(0)
})
process.on('exit', stop)
setInterval(
  () => send({ type: 'memoryUsage', rssBytes: process.memoryUsage.rss() }),
  30_000
).unref()
