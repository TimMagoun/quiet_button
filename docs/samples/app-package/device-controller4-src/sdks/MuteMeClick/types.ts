import type { Device, HID } from 'node-hid'

import { ButtonPressEvent, ClickEffectWithOptions, Noop, StateId } from '../../types'

export type ConnectedDeviceProps = {
  revision: string
  deviceName: string
  product: string
  serialNumber: string
  vendorId: string // Assumed to be a string, adjust based on actual data type (could be number if using numerical IDs)
  productId: string // Assumed to be a string, for the same reason as above
}

export type ConnectedDevice = ConnectedDeviceProps & {
  hidDevice: HID
}

export type DeviceProperties = Device & { deviceName: string }

export type MuteMeClickSDKConfig = {
  states: {
    top: Record<StateId, ClickEffectWithOptions>
    bottom: Record<StateId, ClickEffectWithOptions>
  }
  enableLongContact?: boolean
  enableDoubleContact?: boolean
}

export type CurrentState = {
  top: null | StateId
  bottom: null | StateId
}

export type PersistData = {
  isInitialized: boolean
  isSuspended: boolean
  currentState: CurrentState
  config: MuteMeClickSDKConfig
}

export type OnPersist = (persistData: PersistData) => void | Noop

export type MuteMeClickSDKEvent = ButtonPressEvent | 'DEVICE_CONNECTION_CHANGE'

export type OnMuteMeClickSDKEvent = (...args: FnArgs) => void | Noop

export type FnArgs<TEvent = MuteMeClickSDKEvent> = TEvent extends 'DEVICE_CONNECTION_CHANGE'
  ? [event: 'DEVICE_CONNECTION_CHANGE', meta: { connectedDevices: ConnectedDeviceProps[] }]
  : TEvent extends ButtonPressEvent
  ? [event: ButtonPressEvent, meta: { buttonId: string }]
  : never

export type LEDGroupId = 'top' | 'bottom'

type ButtonIds = 'top' | 'right' | 'bottom' | 'left'
