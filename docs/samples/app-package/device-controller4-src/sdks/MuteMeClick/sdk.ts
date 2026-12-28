import { randomUUID } from 'crypto'
import merge from 'deepmerge'
import { Device, devices as getDevices, HID } from 'node-hid'
import * as usbDetect from 'usb-detection'
import util from 'util'

import { ButtonStateMachine } from '../../common/ButtonStateMachine'
import {
  generateBrightColor,
  generateBrightnessGradient,
  generateDimColor,
  generateHueGradient,
  generateRandomHexColor,
  rgbStringToRgbArray
} from '../../common/color'
import { consoleColorFromRGB, consoleColors } from '../../common/log'
import { MakeEventEmitter } from '../../common/MakeEventEmitter'
import { MakeHIDRecovery } from '../../common/MakeHIDRecovery'
import { MakeLogger } from '../../common/MakeLogger'
import { randomSleep, sleep } from '../../common/sleep'
import {
  ClickEffectWithOptions,
  Color,
  DeepPartial,
  Effect,
  EffectWithOptions,
  StateId,
  TaskId,
  ToRunnerMessage
} from '../../types'
import {
  ConnectedDevice,
  CurrentState,
  DeviceProperties,
  LEDGroupId,
  MuteMeClickSDKConfig,
  OnMuteMeClickSDKEvent,
  OnPersist
} from './types'

type ExcludesFalse = <T>(x: T | false) => x is T
const log = MakeLogger('click-sdk')

const [onEvent, emit] = MakeEventEmitter<OnMuteMeClickSDKEvent>()
const [onPersist, _persist] = MakeEventEmitter<OnPersist>()

const supportedDevices = [
  { vendorId: 0x3603, productId: 0x0008, deviceName: 'MuteMe Mini USB 8' }, //placeholder for future devices
  { vendorId: 0x3603, productId: 0x0009, deviceName: 'MuteMe Mini USB 9' } //placeholder for future devices
]

const defaultSDKConfig: MuteMeClickSDKConfig = {
  states: {
    top: {},
    bottom: {}
  },
  enableLongContact: false,
  enableDoubleContact: false
}

const sdkStore = {
  isInitialized: false,
  isSuspended: false,
  isUSBMonitoring: false,
  connectedDevices: [] as ConnectedDevice[],
  currentState: {
    top: null,
    bottom: null
  } as CurrentState,
  config: defaultSDKConfig,
  currentWriteTask: null as TaskId | null
}

const persist = () => {
  _persist({
    isInitialized: sdkStore.isInitialized,
    isSuspended: sdkStore.isSuspended,
    currentState: sdkStore.currentState,
    config: sdkStore.config
  })
}

const omitHIDDevice = (connectedDevice: ConnectedDevice) => {
  const { hidDevice: _, ...rest } = connectedDevice
  return rest
}

let lastEmittedDeviceKey: string | null = null
// Deduped via Set: on Windows one physical device can enumerate as multiple
// HID interfaces; both sides of the reconcile comparison must collapse those
// or the keys permanently drift and reconcile fires every tick.
const deviceSetKey = (devices: ConnectedDevice[]) =>
  [...new Set(devices.map(d => `${d.vendorId}:${d.productId}:${d.serialNumber ?? ''}`))]
    .sort()
    .join('|')

const setConnectedDevices = (connectedDevices: ConnectedDevice[]) => {
  sdkStore.connectedDevices = connectedDevices
  // Only notify consumers when the device set actually changes. A flapping HID
  // handle / repeated reconnects would otherwise emit a storm of identical events.
  const key = deviceSetKey(connectedDevices)
  if (key !== lastEmittedDeviceKey) {
    lastEmittedDeviceKey = key
    emit('DEVICE_CONNECTION_CHANGE', { connectedDevices: connectedDevices.map(omitHIDDevice) })
  }
  persist()
}

const commonConfig = {
  enableLongContact: () => sdkStore.config.enableLongContact,
  enableDoubleContact: () => sdkStore.config.enableDoubleContact,
  onButtonPressEvent: emit
}

const buttons = {
  bottom: ButtonStateMachine({ ...commonConfig, buttonId: 'bottom' }),
  right: ButtonStateMachine({ ...commonConfig, buttonId: 'right' }),
  top: ButtonStateMachine({ ...commonConfig, buttonId: 'top' }),
  left: ButtonStateMachine({ ...commonConfig, buttonId: 'left' })
}

const HandleReadFromDevice = (deviceProps: DeviceProperties) => (data: number[]) => {
  // log(`got a read from device ${deviceProps.deviceName}`, { data, int: data[3] })
  const value = data[3]
  if (value === 1) {
    buttons.bottom('pressStart')
  } else if (value === 3) {
    buttons.bottom('pressEnd')
  } else if (value === 10) {
    buttons.right('pressStart')
  } else if (value === 12) {
    buttons.right('pressEnd')
  } else if (value === 4) {
    buttons.top('pressStart')
  } else if (value === 6) {
    buttons.top('pressEnd')
  } else if (value === 7) {
    buttons.left('pressStart')
  } else if (value === 9) {
    buttons.left('pressEnd')
  }
}

const HandleErrorFromDevice = (deviceProps: DeviceProperties) => (error: unknown) => {
  log(`got an error from device ${deviceProps.deviceName}/${deviceProps.product}`, { error })
  attemptConnectToDevices()
}

const getStepsFromSpeed = (speed = 1000) => {
  const steps = Math.floor(speed / WRITE_CYCLE_MS)
  return steps
}
const getGroupColors = (effect: ClickEffectWithOptions) => {
  let groupColors = ['#000000']
  if (!effect) return groupColors
  switch (effect.effect) {
    case 'bright':
      groupColors = generateBrightColor(effect.hexColor, 10)
      break
    case 'dim':
      groupColors = generateDimColor(effect.hexColor, 10)
      break
    case 'slowPulse':
      groupColors = generateBrightnessGradient(effect.hexColor, 30)
      break
    case 'fastPulse':
      groupColors = generateBrightnessGradient(effect.hexColor, 10)
      break
    case 'off':
      groupColors = ['#000000']
      break
    case 'rainbow':
      groupColors = generateHueGradient('#ff0000', getStepsFromSpeed(effect.speed ?? 5000))
      break
    case 'pulse':
      groupColors = generateBrightnessGradient(
        effect.hexColor,
        getStepsFromSpeed(effect.speed ?? 1000)
      )
      break
  }
  return groupColors
}

const createLEDGroups = () => {
  const topState = sdkStore.currentState.top
  const bottomState = sdkStore.currentState.bottom
  const topGroupEffect = sdkStore.config.states.top[topState]
  const bottomGroupEffect = sdkStore.config.states.bottom[bottomState]

  const topGroupColors = getGroupColors(topGroupEffect)
  const bottomGroupColors = getGroupColors(bottomGroupEffect)

  return [topGroupColors, bottomGroupColors]
}

const WRITE_CYCLE_MS = 50
// [report, 3 bytes of top led group, 3 bytes of bottom led group, fn, extra]
const writeToClick = async (taskId: TaskId) => {
  const [topLedGroupColors, bottomLedGroupColors] = createLEDGroups()
  const lengths = [topLedGroupColors.length, bottomLedGroupColors.length]
  const lcm = lengths[0] * lengths[1]
  // log('lengths', lengths)

  const start = 0
  let count = 0
  let errors = 0
  // eslint-disable-next-line no-constant-condition
  while (sdkStore.connectedDevices.length > 0) {
    const topLedGroupString = topLedGroupColors[(start + count) % topLedGroupColors.length]
    const bottomLedGroupString = bottomLedGroupColors[(start + count) % bottomLedGroupColors.length]
    const report = [0x00]
    const topLedGroup = rgbStringToRgbArray(topLedGroupString)
    const bottomLedGroup = rgbStringToRgbArray(bottomLedGroupString)
    const fn = [0x01]
    const extra = [0x00]
    const data = [...report, ...bottomLedGroup, ...topLedGroup, ...fn, ...extra]

    sdkStore.connectedDevices.forEach(async device => {
      const { hidDevice, deviceName, product } = device
      if (hidDevice) {
        try {
          hidDevice.write(data)
          // log('WR', consoleColorFromRGB(bottomLedGroup), `bottom`, Buffer.from(bottomLedGroup), consoleColorFromRGB(topLedGroup), `top`, Buffer.from(topLedGroup), consoleColors.reset) // eslint-disable-line prettier/prettier
        } catch (error) {
          log.error(`${deviceName}/${product}: ${error}`)
          errors++
        }
      }
    })

    if (errors > 10) {
      log.error(`too many errors, killing this task`)
      return
    }

    await sleep(WRITE_CYCLE_MS)

    if (taskId !== sdkStore.currentWriteTask) {
      // log('ending this write task because a new one has started')
      return
    }
    count = (count + 1) % lcm
  }
}

const initializeDevice = (deviceProps: DeviceProperties, path: string) => {
  const hidDevice = new HID(path)
  try {
    //@ts-ignore -- for some reason this type is boolean but it needs a number
    hidDevice.setNonBlocking(1)
  } catch (error) {
    // A failed setup must not leak the handle into the next recovery attempt.
    hidDevice.close()
    throw error
  }
  hidDevice.on('data', HandleReadFromDevice(deviceProps))
  hidDevice.on('error', error => {
    if (process.platform === 'win32') {
      if (!sdkStore.isSuspended) windowsRecovery.invalidate(hidDevice)
    } else {
      HandleErrorFromDevice(deviceProps)(error)
    }
  })
  log(`opened connection to ${deviceProps.deviceName}/${deviceProps.product}`)
  return hidDevice
}

const closeExistingConnections = () => {
  if (!sdkStore.connectedDevices.length) return
  sdkStore.connectedDevices.forEach(device => {
    const { hidDevice, deviceName, product } = device
    if (hidDevice) {
      const data = [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
      try {
        hidDevice.write(data)
      } catch (error) {
        log.error(`${deviceName}/${product}: ${error}`)
      }
      hidDevice.removeAllListeners()
      hidDevice.close()
      log(`closed connection to ${deviceName}/${product}`)
    }
  })
  sdkStore.connectedDevices = []
}

const CONNECTION_DELAY = 1000
// Overlapping attempts (init + USB add event + the reconcile loop) are unsafe:
// handles are opened synchronously but only registered in sdkStore after
// CONNECTION_DELAY, and closeExistingConnections only closes registered
// handles. A second attempt in that window leaks the first attempt's handle —
// on macOS (exclusive opens) every later open then fails against our own
// leaked handle. Skipped attempts are retried by the 5s reconcile loop.
let isConnectAttemptInProgress = false
// Log a device's open failure once per failure episode instead of on every
// reconcile retry; cleared when an open for that device succeeds.
const loggedOpenFailures = new Set<string>()
const windowsRecovery = MakeHIDRecovery<ConnectedDevice>({
  findDevices: () =>
    getDevices().filter(
      device =>
        supportedDevices.some(
          supported =>
            supported.vendorId == device.vendorId && supported.productId == device.productId
        ) && ['MuteMe Click'].includes(device.product)
    ),
  connect: device => {
    const supported = supportedDevices.find(
      supported => supported.vendorId == device.vendorId && supported.productId == device.productId
    )
    const deviceName = supported.deviceName
    return {
      deviceName,
      revision: device.release.toString(16),
      vendorId: device.vendorId.toString(16),
      productId: device.productId.toString(16),
      product: device.product,
      serialNumber: device.serialNumber,
      hidDevice: initializeDevice({ ...device, deviceName }, device.path)
    }
  },
  getConnected: () => sdkStore.connectedDevices,
  setConnected: setConnectedDevices,
  onChanged: () => sendLast(),
  onError: error => log.error('Windows HID recovery failed', { error }),
  settleDelay: CONNECTION_DELAY
})

const attemptConnectToDevices = () => {
  if (process.platform === 'win32') {
    if (!sdkStore.isSuspended) windowsRecovery.request()
    return
  }
  if (isConnectAttemptInProgress) return
  isConnectAttemptInProgress = true
  closeExistingConnections()
  const isLinux = process.platform === 'linux'
  let enumeratedDevices: Device[] = []
  try {
    enumeratedDevices = getDevices()
  } catch (error) {
    log.error('failed to enumerate devices', { error })
    isConnectAttemptInProgress = false
    return
  }
  const connectedDevices = enumeratedDevices
    .map(device => {
      const supportedDevice = supportedDevices.find(
        supportedDevice =>
          supportedDevice.vendorId == device.vendorId &&
          supportedDevice.productId == device.productId &&
          (isLinux || ['MuteMe Click'].includes(device.product))
      )
      if (supportedDevice) {
        const failureKey = `${device.vendorId}:${device.productId}:${device.path ?? ''}`
        try {
          const hidDevice = initializeDevice(
            { ...device, deviceName: supportedDevice.deviceName },
            device.path
          )
          loggedOpenFailures.delete(failureKey)
          return {
            deviceName: supportedDevice.deviceName,
            revision: device.release.toString(16),
            vendorId: device.vendorId.toString(16), // Convert to string and assuming hexadecimal representation
            productId: device.productId.toString(16), // Convert to string and assuming hexadecimal representation
            product: device.product,
            serialNumber: device.serialNumber,
            hidDevice
          }
        } catch (error) {
          if (!loggedOpenFailures.has(failureKey)) {
            loggedOpenFailures.add(failureKey)
            log.error(
              `couldn't connect to device ${supportedDevice.deviceName}/${device.product}`,
              { error }
            )
          }
          return false
        }
      } else {
        return false
      }
    })
    .filter((Boolean as unknown) as ExcludesFalse)

  sleep(CONNECTION_DELAY).then(() => {
    setConnectedDevices(connectedDevices)
    sendLast()
    isConnectAttemptInProgress = false
  })
}

const startUSBMonitor = () => {
  if (sdkStore.isUSBMonitoring) return

  usbDetect.startMonitoring()
  supportedDevices.forEach(({ vendorId, productId, deviceName }) => {
    usbDetect.on(`add:${vendorId}:${productId}`, async () => {
      if (sdkStore.isSuspended) return
      log(`detected a new ${deviceName} plugged in`)
      await randomSleep(1000)
      attemptConnectToDevices()
    })
  })

  sdkStore.isUSBMonitoring = true
}

const stopUSBMonitor = () => {
  if (!sdkStore.isUSBMonitoring) return

  usbDetect.stopMonitoring()

  sdkStore.isUSBMonitoring = false
  log('stopped usb monitor')
}

const RECONCILE_INTERVAL_MS = 5000
let reconcileTimer: NodeJS.Timeout | null = null

// Cheap enumeration (no HID handle opened) of the supported devices present.
const getPresentSupportedKey = (): string | null => {
  try {
    const isLinux = process.platform === 'linux'
    return [
      ...new Set(
        getDevices()
          .filter(
            device =>
              supportedDevices.some(
                s => s.vendorId == device.vendorId && s.productId == device.productId
              ) && (isLinux || ['MuteMe Click'].includes(device.product))
          )
          .map(d => `${d.vendorId.toString(16)}:${d.productId.toString(16)}:${d.serialNumber ?? ''}`)
      )
    ]
      .sort()
      .join('|')
  } catch (error) {
    log.error('reconcile: failed to enumerate devices', { error })
    return null
  }
}

// Safety net: if the devices physically present no longer match what we're
// connected to (a missed USB event, a device that appeared late or in an
// abnormal state, or a stale handle) reconnect so the device is always picked
// up and re-colored, even without a USB add event.
// A drift that persists across ticks (e.g. another process holds the device
// exclusively on macOS) retries every 5s; announce each episode only once.
let lastLoggedDriftKey: string | null = null
const reconcileConnections = () => {
  if (sdkStore.isSuspended) return
  const presentKey = getPresentSupportedKey()
  if (presentKey === null) return
  if (presentKey !== deviceSetKey(sdkStore.connectedDevices)) {
    if (presentKey !== lastLoggedDriftKey) {
      lastLoggedDriftKey = presentKey
      log('reconcile: connected devices drifted from devices present, reconnecting')
    }
    attemptConnectToDevices()
  } else {
    lastLoggedDriftKey = null
  }
}

const startReconcileLoop = () => {
  // Avoid idle Windows enumeration while investigating keyboard disruption.
  // Startup, USB events and resume use bounded recovery windows instead.
  if (process.platform === 'win32') return
  if (reconcileTimer) return
  reconcileTimer = setInterval(reconcileConnections, RECONCILE_INTERVAL_MS)
}

const stopReconcileLoop = () => {
  if (reconcileTimer) {
    clearInterval(reconcileTimer)
    reconcileTimer = null
  }
}

const suspend = () => {
  if (sdkStore.isSuspended) return
  windowsRecovery.cancel()
  closeExistingConnections()
  sdkStore.isSuspended = true
  log('suspended')
}

const resume = () => {
  if (!sdkStore.isSuspended) return
  if (process.platform === 'win32') {
    sdkStore.isSuspended = false
    windowsRecovery.request()
    log('resumed; starting bounded device recovery')
    return
  }
  attemptConnectToDevices()
  sdkStore.isSuspended = false
  log('resumed')
}

const kill = () => {
  windowsRecovery.dispose()
  sdkStore.currentWriteTask = null
  closeExistingConnections()
  stopUSBMonitor()
  stopReconcileLoop()
}

const init = (config: MuteMeClickSDKConfig) => {
  if (sdkStore.isInitialized) return

  const initialConfig = merge(sdkStore.config, config)
  sdkStore.config = initialConfig
  log('initial config is:', util.inspect(initialConfig, false, null, true))

  attemptConnectToDevices()
  startUSBMonitor()
  startReconcileLoop()

  sdkStore.isInitialized = true
  log('initialized')
}

const changeState = (state: StateId, ledGroup: LEDGroupId) => {
  sdkStore.currentState[ledGroup] = state
  const taskId = randomUUID()
  sdkStore.currentWriteTask = taskId
  writeToClick(taskId)
}

const sendLast = () => {
  if (sdkStore.currentState) {
    const taskId = randomUUID()
    sdkStore.currentWriteTask = taskId
    writeToClick(taskId)
  }
}

const updateStateConfig = (config: DeepPartial<MuteMeClickSDKConfig>) => {
  log('updating part of config:', util.inspect(config, false, null, true))
  const newConfig = merge(sdkStore.config, config) as MuteMeClickSDKConfig
  sdkStore.config = newConfig
  sendLast()
}

const writeDirect = (bottomHexColor: string, topHexColor: string) => {
  const report = [0x00]
  const bottomLedGroup = rgbStringToRgbArray(bottomHexColor)
  const topLedGroup = rgbStringToRgbArray(topHexColor)
  const fn = [0x01]
  const extra = [0x00]
  const data = [...report, ...bottomLedGroup, ...topLedGroup, ...fn, ...extra]

  sdkStore.connectedDevices.forEach(device => {
    const { hidDevice, deviceName, product } = device
    if (hidDevice) {
      try {
        hidDevice.write(data)
      } catch (error) {
        log.error(`${deviceName}/${product}: ${error}`)
      }
    }
  })
}

const testLeds = async () => {
  if (!sdkStore.connectedDevices.length) return

  const taskId = randomUUID()
  sdkStore.currentWriteTask = taskId

  const steps = [
    { bottomHexColor: '#FF0000', topHexColor: '#000000' },
    { bottomHexColor: '#000000', topHexColor: '#00FF00' },
    { bottomHexColor: '#0000FF', topHexColor: '#FFFF00' },
    { bottomHexColor: '#00FFFF', topHexColor: '#FF00FF' },
    { bottomHexColor: '#FFFFFF', topHexColor: '#FFFFFF' }
  ]
  const delay = 350

  for (const step of steps) {
    if (sdkStore.currentWriteTask !== taskId) return
    writeDirect(step.bottomHexColor, step.topHexColor)
    await sleep(delay)
  }

  if (sdkStore.currentWriteTask === taskId) {
    sendLast()
  }
}

// const activateBootloader = () => {
//   sdkStore.connectedDevices.forEach(device => {
//     const { hidDevice, deviceName } = device
//     if (hidDevice) {
//       log(`Triggering bootloader mode for ${deviceName}`)
//       const data = [0x00, 0x09]
//       hidDevice.write(data)
//     }
//   })
// }

// const sendColor = (hidDevice: HID, color: Color) => {
//   log(`testing leds with color=${color}`)
//   const byteData = colorBytes[color]
//   const data = [0x00, 0x00 + byteData]
//   hidDevice.write(data)
// }

const handleTask = (message: ToRunnerMessage, resolve: (result: any) => void) => {
  const { type, payload } = message

  switch (type) {
    case 'init':
      init(payload.config)
      resolve(true)
      break
    case 'updateStateConfig':
      updateStateConfig(payload.config)
      resolve(true)
      break
    case 'changeState':
      changeState(payload.state, payload.ledGroup)
      resolve(true)
      break
    case 'sendLast':
      sendLast()
      resolve(true)
      break
    case 'activateBootloader':
      // activateBootloader()
      resolve(true)
      break
    case 'restartDevice':
      // restartDevice()
      resolve(true)
      break
    case 'eraseDevice':
      // eraseDevice()
      resolve(true)
      break
    case 'testLeds':
      testLeds()
      resolve(true)
      break
    case 'suspend':
      suspend()
      resolve(true)
      break
    case 'resume':
      resume()
      resolve(true)
      break
    case 'getConnectedDevices':
      resolve(sdkStore.connectedDevices.map(omitHIDDevice))
      break
  }

  persist()
}

export default {
  handleTask,
  onEvent,
  onPersist,
  kill
}
