import { exec } from 'child_process'
import merge from 'deepmerge'
import os from 'os'
import { SerialPort } from 'serialport' // Import SerialPort without list
import * as usbDetect from 'usb-detection'

import { ButtonStateMachine } from '../../common/ButtonStateMachine'
import { MakeEventEmitter } from '../../common/MakeEventEmitter'
import { MakeLogger } from '../../common/MakeLogger'
import { randomSleep, sleep } from '../../common/sleep' // Import sleep functions
import { Color, DeepPartial, Effect, StateId, ToRunnerMessage } from '../../types' // Include Color here
import {
  ConnectedDeviceProps,
  MuteMeOriginalsSDKConfig,
  OnMuteMeOriginalsSDKEvent,
  OnPersist
} from './types'

// Logger setup
const log = MakeLogger('originals-sdk')

// Enhanced Logging Flag
const enhancedLogs = false // Set to true to enable enhanced logging

// Conditional Log Function
const conditionalLog = (...args: any[]) => {
  if (enhancedLogs) {
    log(...args) // Standard logging using MakeLogger
    console.log(...args) // Additional console logging for enhanced logs
  }
}

const [onEvent, emit] = MakeEventEmitter<OnMuteMeOriginalsSDKEvent>()
const [onPersist, _persist] = MakeEventEmitter<OnPersist>()

const defaultSDKConfig: MuteMeOriginalsSDKConfig = {
  states: {},
  enableLongContact: false,
  enableDoubleContact: false
}

interface PortInfo {
  path: string
  manufacturer?: string
  serialNumber?: string
  pnpId?: string
  locationId?: string
  productId?: string
  vendorId?: string
}

interface ConnectedDevice {
  currentStep: number
  isInPulseMode: boolean
  pulseColor: string
  pulseEffect: string
  pulseRGB?: number[]
  deviceName: string
  serialPort: SerialPort
  isPortOpen: boolean
  vendorId: string
  productId: string
  serialNumber: string
  revision?: string
  keepAliveTimeout: NodeJS.Timeout | null
  effectInterval: NodeJS.Timeout | null
  isButtonPressed: boolean
  buttonStateMachine: (event: 'pressStart' | 'pressEnd') => void
  lock: Lock
  uniqueId: string
}

// A helper function to get RGB values for a color
const getRGBForColor = (color: Color): number[] => {
  switch (color) {
    case 'red':
      return [255, 0, 0]
    case 'green':
      return [0, 255, 0]
    case 'blue':
      return [0, 0, 255]
    case 'purple':
      return [255, 0, 255]
    case 'yellow':
      return [255, 255, 0]
    case 'cyan':
      return [0, 255, 255]
    case 'white':
      return [255, 255, 255]
    default:
      return [0, 0, 0]
  }
}

const sdkStore = {
  isInitialized: false,
  isSuspended: false,
  isUSBMonitoring: false,
  connectedDevices: [] as ConnectedDevice[],
  currentState: null as StateId | null,
  config: defaultSDKConfig
}

const generateUniqueId = (path: string, locationId: string): string => {
  return `${path}-${locationId}`
}

const MAX_POLL_ATTEMPTS = 3
const POLL_INTERVAL = 2000

let currentPollAttempts = 0
let pollingActive = false
let usbEventTriggered = false
let isSystemSuspending = false
let isShuttingDown = false
let shutdownPromise: Promise<void> | null = null

const poll = async (): Promise<void> => {
  if (isShuttingDown || sdkStore.isSuspended || isSystemSuspending || usbEventTriggered) return

  if (currentPollAttempts >= MAX_POLL_ATTEMPTS) {
    conditionalLog('Max polling attempts reached. Stopping polling.')
    pollingActive = false
    return
  }

  pollingActive = true
  currentPollAttempts++

  conditionalLog(`Polling attempt ${currentPollAttempts}/${MAX_POLL_ATTEMPTS}`)
  await attemptConnectToDevices()

  if (pollingActive) {
    setTimeout(poll, POLL_INTERVAL)
  }
}

const persist = (): void => {
  _persist({
    isInitialized: sdkStore.isInitialized,
    isSuspended: sdkStore.isSuspended,
    currentState: sdkStore.currentState,
    config: sdkStore.config
  })
}

const omitSerialPort = (connectedDevice: ConnectedDevice): ConnectedDeviceProps => {
  const {
    serialPort,
    keepAliveTimeout,
    effectInterval,
    buttonStateMachine,
    isInPulseMode,
    pulseColor,
    pulseEffect,
    pulseRGB,
    currentStep,
    ...rest
  } = connectedDevice
  return {
    ...rest,
    revision: connectedDevice.revision || '',
    product: connectedDevice.productId || '',
    serialNumber: connectedDevice.serialNumber || '',
    vendorId: connectedDevice.vendorId || '',
    productId: connectedDevice.productId || ''
  }
}

class Lock {
  private _locked = false
  private _waiting: (() => void)[] = []

  async acquire(): Promise<void> {
    while (this._locked) {
      await new Promise<void>(resolve => this._waiting.push(resolve))
    }
    this._locked = true
  }

  release(): void {
    this._locked = false
    if (this._waiting.length > 0) {
      const resolve = this._waiting.shift()
      if (resolve) resolve()
    }
  }
}

const serialPortLock = new Lock()

let lastEmittedDeviceKey: string | null = null
const deviceSetKey = (devices: ConnectedDevice[]) =>
  devices
    .map(d => `${d.vendorId}:${d.productId}:${d.serialNumber ?? ''}`)
    .sort()
    .join('|')

const setConnectedDevices = (connectedDevices: ConnectedDevice[]): void => {
  conditionalLog(`Updating connected devices:`, connectedDevices)
  sdkStore.connectedDevices = connectedDevices
  // Only notify consumers when the device set actually changes. A flapping HID
  // handle / repeated reconnects would otherwise emit a storm of identical events.
  const key = deviceSetKey(connectedDevices)
  if (key !== lastEmittedDeviceKey) {
    lastEmittedDeviceKey = key
    emit('DEVICE_CONNECTION_CHANGE', {
      connectedDevices: connectedDevices.map(omitSerialPort)
    })
  }
  persist()
}

const adjustBrightness = (rgb: number[], brightness: number): number[] => {
  return rgb.map(value => Math.round(value * brightness))
}

const createPatternFromPreferences = (state: StateId): number[] => {
  let pattern = [65] // Start with 65
  if (state in sdkStore.config.states) {
    const stateConfig = sdkStore.config.states[state]
    const { effect } = stateConfig

    // Default RGB values
    let rgb = [0, 0, 0]

    // Map colors to RGB values
    if (effect !== 'off') {
      const { color } = stateConfig
      rgb = getRGBForColor(color)

      // Adjust brightness based on effect
      let brightness = 0.2 // Default is partial brightness
      switch (effect) {
        case 'dim':
          brightness = 0.1 // Reduced to 10% brightness for dim effect
          break
        case 'bright':
          brightness = 0.7 // Full brightness
          break
        // For pulse effects, we'll handle brightness in the effect functions
        case 'fastPulse':
        case 'slowPulse':
          brightness = 0.3 // Start with partial brightness
          break
      }

      // Apply brightness to RGB values
      rgb = adjustBrightness(rgb, brightness)

      // Build the pattern for 4 LEDs
      for (let i = 0; i < 4; i++) {
        pattern.push(...rgb)
      }
    } else {
      // If effect is 'off', turn off all LEDs
      pattern = [65, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] // All LEDs off
    }
  } else {
    // Default pattern if state is not in config
    pattern = [65, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] // All LEDs off
  }

  return pattern
}

const handlePulseEffect = (
  serialPort: SerialPort,
  stateConfig: any,
  device: ConnectedDevice
): void => {
  const { color, effect } = stateConfig

  // If we're already running the same pulse effect, don't restart it
  if (
    device.effectInterval &&
    device.isInPulseMode &&
    device.pulseColor === color &&
    device.pulseEffect === effect
  ) {
    conditionalLog(`Already running same pulse effect for ${device.uniqueId}, not restarting`)
    return
  }

  // Clean up any existing effects
  if (device.effectInterval) {
    clearInterval(device.effectInterval)
    device.effectInterval = null
  }

  if (device.keepAliveTimeout) {
    clearTimeout(device.keepAliveTimeout)
    device.keepAliveTimeout = null
  }

  // Set up parameters for the pulse effect
  const rgb = getRGBForColor(color)
  const pulseDuration = effect === 'fastPulse' ? 1000 : 2000
  const intervalTime = 50
  const steps = pulseDuration / intervalTime

  // Update device state
  device.isInPulseMode = true
  device.pulseColor = color
  device.pulseEffect = effect
  device.pulseRGB = rgb
  device.currentStep = device.currentStep || 0

  // Create the pulse effect interval
  device.effectInterval = setInterval(() => {
    // Skip if the port is closed or device is no longer in pulse mode
    if (
      isShuttingDown ||
      closingConnections.has(device) ||
      !serialPort.isOpen ||
      !device.isInPulseMode
    ) {
      if (device.effectInterval) {
        clearInterval(device.effectInterval)
        device.effectInterval = null
      }
      return
    }

    try {
      // Calculate pulse effect
      const progress = (device.currentStep % steps) / steps
      const brightness = (Math.sin(progress * 2 * Math.PI - Math.PI / 2) + 1) / 2

      const adjustedRgb = adjustBrightness(device.pulseRGB || rgb, brightness)
      const pattern = [65]

      // Build pattern for 4 LEDs
      for (let i = 0; i < 4; i++) {
        pattern.push(...adjustedRgb)
      }

      serialPort.write(Buffer.from(pattern), (err?: Error) => {
        if (err) {
          log.error(`Error writing to serial port:`, err.message)
        }
      })

      // Increment step counter
      device.currentStep = (device.currentStep + 1) % 10000
    } catch (error) {
      log.error(`Error in pulse effect for device ${device.uniqueId}:`, error)
    }
  }, intervalTime)

  conditionalLog(`Started new pulse effect for device ${device.uniqueId}`)
}

const writeToDevice = async (state: StateId, device: ConnectedDevice): Promise<void> => {
  conditionalLog(`Attempting to write state ${state} to device ${device.uniqueId}`)

  // Use a try/finally to ensure lock is always released
  try {
    await device.lock.acquire()

    const { serialPort } = device
    if (isShuttingDown || closingConnections.has(device)) return

    if (!serialPort.isOpen) {
      log.error(`Serial port is not open for device ${device.deviceName}, cannot write`)
      return
    }

    const stateConfig = sdkStore.config.states[state]
    if (!stateConfig) {
      log.error(`No state config found for state ${state}`)
      return
    }

    const { effect } = stateConfig

    // Handle pulse effects
    if (effect === 'fastPulse' || effect === 'slowPulse') {
      handlePulseEffect(serialPort, stateConfig, device)
      return
    }

    // For non-pulse effects, turn off pulse mode
    device.isInPulseMode = false

    // Clear any existing effect intervals
    if (device.effectInterval) {
      clearInterval(device.effectInterval)
      device.effectInterval = null
    }

    // Send the static color pattern
    const pattern = createPatternFromPreferences(state)

    serialPort.write(Buffer.from(pattern), (err?: Error) => {
      if (err) {
        log.error(`Error writing to serial port:`, err?.message)
      } else {
        conditionalLog(`Pattern sent to device ${device.deviceName}`)
      }
    })

    // Set up keep-alive for static colors
    if (device.keepAliveTimeout) {
      clearTimeout(device.keepAliveTimeout)
    }

    device.keepAliveTimeout = setTimeout(() => {
      if (!device.isInPulseMode) {
        writeToDevice(state, device).catch(error =>
          log.error(`Error in keep-alive writeToDevice: ${error}`)
        )
      }
    }, 3000)
  } catch (error) {
    log.error(`Unexpected error in writeToDevice for ${device.uniqueId}:`, error)
  } finally {
    device.lock.release()
    conditionalLog(`Released lock for device ${device.uniqueId}`)
  }
}

const serialPortMap = new Map<string, SerialPort>()
const openingPorts = new WeakMap<SerialPort, Promise<void>>()
const closingConnections = new WeakMap<ConnectedDevice, Promise<void>>()

const initializeDevice = (path: string): SerialPort => {
  if (serialPortMap.has(path)) {
    conditionalLog(`Serial port for path ${path} already initialized.`)
    return serialPortMap.get(path)!
  }

  const serialPort = new SerialPort({
    path,
    baudRate: 9600,
    autoOpen: false
  })

  serialPortMap.set(path, serialPort)
  conditionalLog(`Initialized SerialPort for path: ${path}`)

  serialPort.on('open', () => {
    conditionalLog(`Serial port ${path} opened successfully`)

    const connectedDevice = sdkStore.connectedDevices.find(device =>
      device.uniqueId.startsWith(path)
    )

    if (connectedDevice) {
      connectedDevice.isPortOpen = true
      conditionalLog(
        `Port ${path} is open. Ready to communicate with ${connectedDevice.deviceName} (${connectedDevice.uniqueId})`
      )

      // Now that the port is open, send the initial LED state
      if (sdkStore.currentState) {
        writeToDevice(sdkStore.currentState, connectedDevice).catch(error =>
          log.error(`Error writing initial state to ${connectedDevice.uniqueId}:`, error)
        )
      }

      serialPort.on('data', (data: Buffer) => handleReadFromDevice(data, connectedDevice))
      serialPort.on('error', (error: Error) => handleErrorFromDevice(error, connectedDevice))
      serialPort.on('close', () => {
        handleCloseFromDevice(connectedDevice)
      })
    } else {
      log.error(`No connectedDevice found for path ${path} upon opening.`)
    }
  })

  serialPort.on('error', (err: Error) => {
    log.error(`Serial port error on ${path}:`, err.message)
  })

  const tryOpenSerialPort = (retryCount = 0): void => {
    if (isShuttingDown || serialPortMap.get(path) !== serialPort) return
    if (serialPort.isOpen || (serialPort as any).opening) {
      conditionalLog(`Serial port at ${path} is already open or opening.`)
      return
    }

    const retryDelay = Math.min(500 * Math.pow(2, retryCount), 4000)

    const opening = new Promise<void>(resolve => {
      serialPort.open((err?: Error) => {
        if (err) {
          log.error(`Error opening serial port:`, err.message)
          if (!isShuttingDown && err.message.includes('Cannot lock port') && retryCount < 3) {
            conditionalLog(`Retrying to open serial port in ${retryDelay / 1000} seconds...`)
            setTimeout(() => tryOpenSerialPort(retryCount + 1), retryDelay)
          } else {
            log.error(`Failed to open serial port after retries.`)
          }
        } else {
          conditionalLog(`Serial port ${path} opened successfully.`)
        }
        resolve()
      })
    })
    openingPorts.set(serialPort, opening)
  }

  tryOpenSerialPort()

  return serialPort
}

const handleReadFromDevice = (data: Buffer, device: ConnectedDevice): void => {
  for (let i = 0; i < data.length; i++) {
    const value = data[i]
    conditionalLog(
      `Received data byte from device ${device.deviceName} (${device.uniqueId}): ${value}`
    )

    if (value === 51) {
      // ASCII code for '3' (button press)
      if (!device.isButtonPressed) {
        device.isButtonPressed = true
        conditionalLog(`Button press detected on device ${device.deviceName} (${device.uniqueId})`)
        device.buttonStateMachine('pressStart')
      }
    } else if (value === 52) {
      // ASCII code for '4' (button release)
      if (device.isButtonPressed) {
        device.isButtonPressed = false
        conditionalLog(
          `Button release detected on device ${device.deviceName} (${device.uniqueId})`
        )
        device.buttonStateMachine('pressEnd')
      }
    } else {
      log.error(
        `Received unexpected data byte from device ${device.deviceName} (${device.uniqueId}): ${value}`
      )
    }
  }
}

const handleErrorFromDevice = (error: Error, device: ConnectedDevice): void => {
  log.error(`Got an error from device ${device.deviceName}`, { error })
  attemptConnectToDevices()
}

const removePortListeners = (serialPort: SerialPort): void => {
  serialPort.removeAllListeners()
  // Writable can emit an error after its write callback has already cleaned up
  // a disconnected port. Keep that error from aborting other devices' shutdown.
  serialPort.on('error', (error: Error) => {
    log.error(`Serial port error on ${serialPort.path}:`, error.message)
  })
}

const handleCloseFromDevice = (device: ConnectedDevice): void => {
  const { serialPort, deviceName, uniqueId } = device
  conditionalLog(
    `Device ${deviceName} (${uniqueId}) at path ${serialPort.path} has been disconnected.`
  )
  const deviceIndex = sdkStore.connectedDevices.findIndex(d => d.uniqueId === uniqueId)

  if (deviceIndex !== -1) {
    device.isPortOpen = false // Mark device as closed
    conditionalLog(`Connection to ${device.deviceName} (${uniqueId}) has been closed.`)

    // Close the serial port if it's still open and remove it from the map
    if (serialPort && serialPort.isOpen) {
      serialPort.close((err?: Error) => {
        if (err) {
          log.error(
            `Error closing serial port for ${device.deviceName} (${uniqueId}):`,
            err.message
          )
        } else {
          conditionalLog(`Closed connection to ${device.deviceName} (${uniqueId})`)
        }

        // Clean up listeners and remove from the map
        removePortListeners(serialPort)
        serialPortMap.delete(serialPort.path) // Ensure the port is removed from the map
        sdkStore.connectedDevices.splice(deviceIndex, 1) // Remove device from the list
        setConnectedDevices(sdkStore.connectedDevices) // Update device list
      })
    } else {
      // Remove from the map if the port is already closed
      removePortListeners(serialPort)
      serialPortMap.delete(serialPort.path)
      sdkStore.connectedDevices.splice(deviceIndex, 1)
      setConnectedDevices(sdkStore.connectedDevices)
    }
  }
}

// PowerShell helper function to execute commands (only on Windows)
const runPowerShellCommand = (command: string): Promise<string> => {
  return new Promise((resolve, reject) => {
    exec(`powershell -Command "${command}"`, (error, stdout, stderr) => {
      if (error) {
        log.error(`Error executing PowerShell: ${error}`)
        reject(error)
      } else if (stderr) {
        log.error(`PowerShell stderr: ${stderr}`)
        reject(stderr)
      } else {
        conditionalLog(`PowerShell output: ${stdout.trim()}`)
        resolve(stdout.trim())
      }
    })
  })
}

// Function to confirm the MuteSync device via PowerShell (only on Windows)
const confirmMuteSyncViaPowerShell = async (port: PortInfo): Promise<boolean> => {
  const getDevicesCommand = `Get-WMIObject Win32_PnPEntity | Where-Object { $_.Name -match 'CP210x' }`

  try {
    const devicesResult = await runPowerShellCommand(getDevicesCommand)

    if (!devicesResult) {
      conditionalLog('No CP210x devices found.')
      return false
    }

    const getDeviceDescCommand = `(Get-WMIObject Win32_PnPEntity | Where-Object { $_.Name -match 'CP210x' }).GetDeviceProperties('DEVPKEY_Device_BusReportedDeviceDesc').DeviceProperties.Data`

    const deviceDescResult = await runPowerShellCommand(getDeviceDescCommand)

    if (deviceDescResult.includes('MuteSync Button')) {
      conditionalLog('MuteSync Button confirmed via PowerShell!')
      return true
    } else {
      conditionalLog('Found Silicon Labs device, but it is not a MuteSync Button.')
      return false
    }
  } catch (error) {
    log.error('Error confirming MuteSync Button via PowerShell. Full Error:', error)
    return false
  }
}

const findMuteSyncPorts = async (attempt = 1, maxAttempts = 3): Promise<PortInfo[]> => {
  if (isShuttingDown) return []
  try {
    const ports = await SerialPort.list()
    if (isShuttingDown) return []
    conditionalLog(`Attempt ${attempt}: Available serial ports:`, ports)

    const matchingPorts: PortInfo[] = []
    const currentOS = os.platform()
    const normalize = (value?: string) => (value || '').trim().toLowerCase()

    if (currentOS === 'win32') {
      const siliconPorts = ports.filter((port: PortInfo) => port.manufacturer?.includes('Silicon'))

      conditionalLog(`Found ${siliconPorts.length} Silicon Labs device(s).`)

      // Parallelize PowerShell confirmations
      const confirmationPromises = siliconPorts.map((port: PortInfo) =>
        confirmMuteSyncViaPowerShell(port)
      )
      const confirmations = await Promise.all(confirmationPromises)

      siliconPorts.forEach((port: PortInfo, index: number) => {
        if (confirmations[index]) {
          conditionalLog('MuteSync Button detected and confirmed:', port)
          matchingPorts.push(port)
        } else {
          conditionalLog('Found Silicon Labs device, but it is not a MuteSync Button:', port)
        }
      })
    } else if (currentOS === 'darwin') {
      conditionalLog('Filtering MuteSync Buttons on macOS...')
      const darwinMatchingPorts = ports.filter((port: PortInfo) => {
        const matchesSerial = port.serialNumber?.includes('MuteSync Button') || false
        const matchesManufacturer = port.manufacturer
          ? port.manufacturer.trim().toLowerCase().includes('commutesync')
          : false
        conditionalLog(`Port: ${port.path}`)
        conditionalLog(`  Serial Number includes 'MuteSync Button': ${matchesSerial}`)
        conditionalLog(`  Manufacturer includes 'commutesync': ${matchesManufacturer}`)

        return matchesManufacturer && (matchesSerial || port.serialNumber)
      })

      if (darwinMatchingPorts.length > 0) {
        conditionalLog('Found MuteSync Button(s) on macOS:', darwinMatchingPorts)
        matchingPorts.push(...darwinMatchingPorts)
      } else {
        conditionalLog('No MuteSync Button found on macOS.')
      }
    } else if (currentOS === 'linux') {
      conditionalLog('Filtering MuteSync Buttons on Linux...')
      const linuxMatchingPorts = ports.filter((port: PortInfo) => {
        const vendorId = normalize(port.vendorId)
        const productId = normalize(port.productId)
        const manufacturer = normalize(port.manufacturer)
        const serialNumber = normalize(port.serialNumber)
        const pnpId = normalize(port.pnpId)
        const path = normalize(port.path)

        const matchesVidPid = vendorId === '10c4' && productId === 'ea60'
        const matchesBrand =
          manufacturer.includes('commutesync') || serialNumber.includes('mutesync')
        const isSerialTty = path.includes('/dev/ttyusb') || path.includes('/dev/ttyacm')
        const matchesPnP = pnpId.includes('10c4') && pnpId.includes('ea60')

        conditionalLog(`Linux Port: ${port.path}`)
        conditionalLog(
          `  VID:PID=${vendorId}:${productId}, matchesVidPid=${matchesVidPid}, matchesBrand=${matchesBrand}, matchesPnP=${matchesPnP}, isSerialTty=${isSerialTty}`
        )

        return (matchesVidPid || matchesBrand || matchesPnP) && isSerialTty
      })

      if (linuxMatchingPorts.length > 0) {
        conditionalLog('Found MuteSync Button(s) on Linux:', linuxMatchingPorts)
        matchingPorts.push(...linuxMatchingPorts)
      } else {
        conditionalLog('No MuteSync Button found on Linux.')
      }
    }

    conditionalLog(`Final Matching MuteSync Ports on Attempt ${attempt}:`, matchingPorts)

    if (!isShuttingDown && matchingPorts.length < 2 && attempt < maxAttempts) {
      const retryDelay = 1000
      conditionalLog(`Not all devices detected. Retrying in ${retryDelay / 1000} seconds...`)
      await sleep(retryDelay)
      return findMuteSyncPorts(attempt + 1, maxAttempts)
    }

    return matchingPorts
  } catch (error) {
    log.error('Error in findMuteSyncPorts:', error)
    throw error
  }
}

// MuteSync can drop an LED frame, so repeat the final off command. The CP210x
// driver can also complete drain() before the 13-byte frame reaches the device.
// Keep the frames spaced out, then leave time for the last one to take effect.
const LED_OFF_REPEAT_INTERVAL_MS = 100
const LED_OFF_SETTLE_MS = 250

const closeDeviceConnection = (device: ConnectedDevice): Promise<void> => {
  const existingClose = closingConnections.get(device)
  if (existingClose) return existingClose
  const { serialPort, deviceName, uniqueId } = device
  device.isInPulseMode = false

  if (device.keepAliveTimeout) {
    clearTimeout(device.keepAliveTimeout)
    device.keepAliveTimeout = null
  }

  if (device.effectInterval) {
    clearInterval(device.effectInterval)
    device.effectInterval = null
  }

  const closing = new Promise<void>(resolve => {
    const cleanup = () => {
      device.isPortOpen = false
      removePortListeners(serialPort)
      serialPortMap.delete(serialPort.path)
      // The port's close event can have already removed this device.
      setConnectedDevices(sdkStore.connectedDevices.filter(d => d.uniqueId !== uniqueId))
      resolve()
    }
    const closePort = () => {
      if (!serialPort.isOpen) {
        cleanup()
        return
      }
      serialPort.close((err?: Error) => {
        if (err) {
          log.error(`Error closing serial port for ${deviceName}:`, err.message)
        } else {
          conditionalLog(`Closed connection to ${deviceName}`)
        }
        cleanup()
      })
    }

    const turnOff = (writesRemaining = 2) => {
      if (!serialPort.isOpen) {
        cleanup()
        return
      }
      const noColorPattern = [65, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
      conditionalLog(`Sending "no color" command to ${deviceName} before closing.`)

      serialPort.write(Buffer.from(noColorPattern), (err?: Error) => {
        if (err || !serialPort.isOpen) {
          if (err) log.error(`Error sending "no color" command to ${deviceName}:`, err.message)
          closePort()
          return
        }
        // Drain the host output, then give the USB serial device time to apply
        // the final frame before closing the port or allowing the runner to exit.
        serialPort.drain((err?: Error) => {
          if (err) {
            log.error(`Error draining serial port for ${deviceName}:`, err.message)
            closePort()
            return
          }
          if (writesRemaining > 1) {
            setTimeout(() => turnOff(writesRemaining - 1), LED_OFF_REPEAT_INTERVAL_MS)
          } else {
            setTimeout(closePort, LED_OFF_SETTLE_MS)
          }
        })
      })
    }

    const opening = openingPorts.get(serialPort)
    if (serialPort.opening && opening) {
      // A quit can arrive while the native port open is still pending.
      void opening.then(() => turnOff())
    } else {
      turnOff()
    }
  })
  closingConnections.set(device, closing)
  return closing
}

const closeExistingConnections = async (): Promise<void> => {
  if (!sdkStore.connectedDevices.length) return

  // Parallelize closing connections
  const closePromises = [...sdkStore.connectedDevices].map(device => closeDeviceConnection(device))

  await Promise.all(closePromises)

  sdkStore.connectedDevices = [] // Clear the list of connected devices
}

let isConnecting = false
const attemptConnectToDevices = async (retryCount = 0): Promise<void> => {
  // Prevent overlapping connection attempts (fast poll + USB events + the slow
  // reconcile loop can all fire at once); findMuteSyncPorts is expensive.
  if (isShuttingDown || isConnecting) return
  isConnecting = true
  try {
    await attemptConnectToDevicesInner(retryCount)
  } finally {
    isConnecting = false
  }
}

const attemptConnectToDevicesInner = async (retryCount = 0): Promise<void> => {
  try {
    const selectedPorts = await findMuteSyncPorts() // Get selected port info
    if (isShuttingDown) return
    conditionalLog('Selected Ports for Connection:', selectedPorts)

    // Collect paths of currently detected devices
    const selectedPaths = selectedPorts.map(port => port.path)

    // Disconnect devices that are no longer present
    const disconnectedDevices = sdkStore.connectedDevices.filter(
      device => !selectedPaths.includes(device.serialPort.path)
    )

    // Parallelize disconnections
    await Promise.all(
      disconnectedDevices.map(device => {
        conditionalLog(`Removing disconnected device: ${device.deviceName} (${device.uniqueId})`)
        return closeDeviceConnection(device)
      })
    )
    if (isShuttingDown) return

    // Update the list of connected devices
    sdkStore.connectedDevices = sdkStore.connectedDevices.filter(device =>
      selectedPaths.includes(device.serialPort.path)
    )

    // Connect to new devices
    const newDevices = selectedPorts.filter(portInfo => {
      const uniqueId = generateUniqueId(portInfo.path, portInfo.locationId || '')
      return !sdkStore.connectedDevices.some(device => device.uniqueId === uniqueId)
    })

    if (newDevices.length > 0) {
      conditionalLog(`Found ${newDevices.length} new device(s) to connect.`)
    }

    // Parallelize connections
    const connectionPromises = newDevices.map(async portInfo => {
      const uniqueId = generateUniqueId(portInfo.path, portInfo.locationId || '')
      const serialPort = initializeDevice(portInfo.path)
      const connectedDevice: ConnectedDevice = {
        deviceName: 'MuteSync Button',
        serialPort,
        isPortOpen: false,
        vendorId: portInfo.vendorId || '',
        productId: portInfo.productId || '',
        serialNumber: portInfo.serialNumber || '',
        revision: '001', // Default revision, MuteSync Button doesn't provide this info on windows and there is only one version available.
        keepAliveTimeout: null,
        effectInterval: null,
        isButtonPressed: false,
        buttonStateMachine: null as any, // Placeholder, will be initialized below
        lock: new Lock(),
        uniqueId,
        isInPulseMode: false,
        pulseColor: '',
        pulseEffect: '',
        currentStep: 0
      }

      // Initialize the ButtonStateMachine for this device
      connectedDevice.buttonStateMachine = ButtonStateMachine({
        enableLongContact: () => sdkStore.config.enableLongContact,
        enableDoubleContact: () => sdkStore.config.enableDoubleContact,
        onButtonPressEvent: event => emit(event, { buttonId: connectedDevice.uniqueId }),
        buttonId: connectedDevice.uniqueId // Use uniqueId as identifier
      })

      sdkStore.connectedDevices.push(connectedDevice)
      conditionalLog(`Connected new device: ${uniqueId}`)
    })

    await Promise.all(connectionPromises)

    // Ensure the connected devices list is updated
    setConnectedDevices(sdkStore.connectedDevices)

    conditionalLog('Current Connected Devices:', sdkStore.connectedDevices.map(omitSerialPort))
  } catch (error) {
    log.error('Error in attemptConnectToDevices:', error)
    if (retryCount < 3) {
      const retryDelay = 1000
      conditionalLog(
        `Retrying to connect to devices in ${retryDelay / 1000} seconds... (Attempt ${
          retryCount + 1
        }/3)`
      )
      setTimeout(() => attemptConnectToDevices(retryCount + 1), retryDelay)
    } else {
      log.error('Failed to connect to devices after multiple attempts.')
    }
  }
}

let usbEventTimeout: NodeJS.Timeout | null = null

const handleUSBAdd = async (device: any): Promise<void> => {
  if (usbEventTimeout) clearTimeout(usbEventTimeout)

  usbEventTimeout = setTimeout(async () => {
    if (sdkStore.isSuspended || isSystemSuspending) return
    conditionalLog(`USB device added: ${JSON.stringify(device)}`)
    await sleep(500)

    currentPollAttempts = 0 // Reset polling attempts
    usbEventTriggered = true // Mark USB event
    conditionalLog('Restarting polling due to USB device addition.')
    usbEventTriggered = false

    if (!pollingActive) {
      poll()
    }
  }, 500) // Reduced debounce time from 1000ms to 500ms
}

const handleUSBRemove = async (device: any): Promise<void> => {
  if (usbEventTimeout) clearTimeout(usbEventTimeout)

  usbEventTimeout = setTimeout(async () => {
    if (sdkStore.isSuspended || isSystemSuspending) return
    conditionalLog(`USB device removed: ${JSON.stringify(device)}`)
    await sleep(500)

    currentPollAttempts = 0 // Reset polling attempts
    usbEventTriggered = true // Mark USB event
    conditionalLog('Restarting polling due to USB device removal.')
    usbEventTriggered = false

    if (!pollingActive) {
      poll()
    }
  }, 500)
}

const startUSBMonitor = (): void => {
  if (isShuttingDown || sdkStore.isUSBMonitoring) return

  usbDetect.startMonitoring()
  usbDetect.on('add', handleUSBAdd)
  usbDetect.on('remove', handleUSBRemove)

  sdkStore.isUSBMonitoring = true
}

const stopUSBMonitor = (): void => {
  if (!sdkStore.isUSBMonitoring) return

  usbDetect.stopMonitoring()

  sdkStore.isUSBMonitoring = false
  conditionalLog('Stopped USB monitor')
}

const SLOW_RECONCILE_INTERVAL_MS = 20000
let slowReconcileTimer: NodeJS.Timeout | null = null

// Safety net: the fast poll() gives up after MAX_POLL_ATTEMPTS. This slow loop
// keeps trying to recover a device that is present but appeared in an abnormal
// state (or whose USB event was missed) and is not connected. It only runs the
// (expensive, PowerShell-backed) port scan while nothing is connected, so it
// never hammers the system while healthy.
const startSlowReconcileLoop = (): void => {
  // Avoid idle Windows enumeration while investigating keyboard disruption.
  // Retain the existing bounded startup/USB-event polling and resume scan.
  if (process.platform === 'win32') return
  if (slowReconcileTimer) return
  slowReconcileTimer = setInterval(() => {
    if (sdkStore.isSuspended || isSystemSuspending) return
    if (sdkStore.connectedDevices.length === 0) {
      conditionalLog('slow reconcile: no devices connected, attempting to reconnect')
      attemptConnectToDevices()
    }
  }, SLOW_RECONCILE_INTERVAL_MS)
}

const stopSlowReconcileLoop = (): void => {
  if (slowReconcileTimer) {
    clearInterval(slowReconcileTimer)
    slowReconcileTimer = null
  }
}

const suspend = async (): Promise<void> => {
  if (sdkStore.isSuspended) return
  isSystemSuspending = true
  await closeExistingConnections()
  sdkStore.isSuspended = true
  isSystemSuspending = false
  stopUSBMonitor()
  conditionalLog('Suspended')
}

let isResuming = false // Lock variable to prevent multiple executions

const resume = async (): Promise<void> => {
  if (isShuttingDown || !sdkStore.isSuspended || isResuming) return // Exit if already resuming or not suspended
  isResuming = true // Set lock
  sdkStore.isSuspended = true // Lock for suspend state

  conditionalLog('System resumed, waiting to stabilize connections...')
  await closeExistingConnections()

  // Wait for the system to fully stabilize before reconnecting
  const stabilizationTime = 3000
  const checkInterval = 500

  for (let elapsed = 0; elapsed < stabilizationTime; elapsed += checkInterval) {
    await sleep(checkInterval)
    conditionalLog(
      `System resumed, stabilizing connections... (${elapsed / 1000 + 0.5}s / ${
        stabilizationTime / 1000
      }s)`
    )
  }

  startUSBMonitor()
  for (let elapsed = 0; elapsed < stabilizationTime; elapsed += checkInterval) {
    await sleep(checkInterval)
    conditionalLog(
      `USB Monitor Started, stabilizing connections... (${elapsed / 1000 + 0.5}s / ${
        stabilizationTime / 1000
      }s)`
    )
  }

  // Attempt to reconnect to the device
  await attemptConnectToDevices()

  sdkStore.isSuspended = false // Unlock suspend state
  isResuming = false // Reset lock
  conditionalLog('Resumed and reconnected to the device')
}

const kill = (): Promise<void> => {
  if (shutdownPromise) return shutdownPromise
  isShuttingDown = true
  pollingActive = false
  if (usbEventTimeout) clearTimeout(usbEventTimeout)
  usbEventTimeout = null
  stopUSBMonitor()
  stopSlowReconcileLoop()
  shutdownPromise = closeExistingConnections()
  return shutdownPromise
}

const testLeds = async (): Promise<void> => {
  const delay = 300 // Reduced from 500ms to 300ms for faster testing
  await Promise.all(
    sdkStore.connectedDevices.map(async device => {
      // Parallelize LED tests
      const { serialPort, isPortOpen, deviceName } = device
      if (isPortOpen) {
        conditionalLog(`Starting LED test for ${deviceName}`)
        const colors: Color[] = ['red', 'green', 'blue', 'cyan', 'purple', 'white']
        for (const color of colors) {
          if (isShuttingDown || closingConnections.has(device) || !serialPort.isOpen) return
          const rgb = getRGBForColor(color)
          const pattern = [65]

          for (let i = 0; i < 4; i++) {
            pattern.push(...rgb)
          }

          serialPort.write(Buffer.from(pattern), (err?: Error) => {
            if (err) {
              log.error(`Error writing to serial port:`, err.message)
            }
          })
          await sleep(delay)
        }
        conditionalLog(`Finished LED test for ${deviceName}`)
        sendLast()
      }
    })
  )
}

const restartDevice = async (): Promise<void> => {
  const delay = 150 // Reduced from 250ms to 150ms for faster cycling
  const cycleCount = 6 // Number of cycles between red and white

  await Promise.all(
    sdkStore.connectedDevices.map(async device => {
      // Parallelize device restarts
      const { serialPort, isPortOpen, deviceName } = device

      if (isPortOpen) {
        conditionalLog(`Cycling colors red and white for device: ${deviceName}`)

        for (let cycle = 0; cycle < cycleCount; cycle++) {
          const colors: Color[] = ['red', 'white', 'blue']

          for (const color of colors) {
            if (isShuttingDown || closingConnections.has(device) || !serialPort.isOpen) return
            let rgb: number[] = [0, 0, 0] // Default off

            // Set RGB values based on the color
            switch (color) {
              case 'red':
                rgb = [75, 0, 0]
                break
              case 'white':
                rgb = [50, 50, 50]
                break
              case 'blue':
                rgb = [0, 0, 75]
                break
              case 'green':
                rgb = [0, 75, 0]
                break
              default:
                rgb = [0, 0, 0] // Off
                break
            }

            // Create pattern
            const pattern = [65]

            // Push RGB values for 4 LEDs
            for (let i = 0; i < 4; i++) {
              pattern.push(...rgb)
            }

            // Write the pattern to the serial port
            serialPort.write(Buffer.from(pattern), (err?: Error) => {
              if (err) {
                log.error(`Error writing to serial port:`, err.message)
              }
            })

            // Wait for the delay before switching to the next color
            await sleep(delay)
          }
        }

        conditionalLog(`Finished color cycling for ${deviceName}`)
        sendLast() // Restore last known state after cycling
      }
    })
  )
}

const init = (config: MuteMeOriginalsSDKConfig): void => {
  if (isShuttingDown || sdkStore.isInitialized) return

  const newConfig = merge(sdkStore.config, config)
  sdkStore.config = newConfig
  conditionalLog('New config is', newConfig)

  attemptConnectToDevices()
  startUSBMonitor()
  poll() // Start polling
  startSlowReconcileLoop()

  sdkStore.isInitialized = true
  conditionalLog('Initialized')
}

const writeToDeviceForAll = async (state: StateId): Promise<void> => {
  await Promise.all(sdkStore.connectedDevices.map(device => writeToDevice(state, device))) // Parallelize writes
}

const changeState = async (state: StateId): Promise<void> => {
  conditionalLog(`Changing state to:`, state)
  sdkStore.currentState = state
  await writeToDeviceForAll(state)
}

const sendLast = async (): Promise<void> => {
  if (sdkStore.currentState) {
    await changeState(sdkStore.currentState)
  }
}

const updateStateConfig = (config: DeepPartial<MuteMeOriginalsSDKConfig>): void => {
  conditionalLog('Updating part of config:', config)
  const newConfig = merge(sdkStore.config, config) as MuteMeOriginalsSDKConfig
  sdkStore.config = newConfig
  conditionalLog('New config is', newConfig)
  sendLast()
}

const handleTask = async (
  message: ToRunnerMessage,
  resolve: (result: any) => void
): Promise<void> => {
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
      await changeState(payload.state)
      resolve(true)
      break
    case 'sendLast':
      await sendLast()
      resolve(true)
      break
    case 'testLeds':
      await testLeds()
      resolve(true)
      break
    case 'suspend':
      await suspend()
      resolve(true)
      break
    case 'resume':
      await resume()
      resolve(true)
      break
    case 'restartDevice':
      await restartDevice()
      resolve(true)
      break
    case 'getConnectedDevices':
      resolve(sdkStore.connectedDevices.map(omitSerialPort))
      break
    default:
      conditionalLog(`Unhandled task type: ${type}`)
      resolve(false)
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
