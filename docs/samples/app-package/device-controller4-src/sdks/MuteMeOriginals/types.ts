import type { Device, HID } from 'node-hid'

import { ButtonPressEvent, EffectWithOptions, Noop, StateId } from '../../types'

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

export type DeviceProperties = Device & { name: string }

export type MuteMeOriginalsSDKConfig = {
  states: Record<StateId, EffectWithOptions>
  enableLongContact?: boolean
  enableDoubleContact?: boolean
}

export type PersistData = {
  isInitialized: boolean
  isSuspended: boolean
  currentState: StateId | null
  config: MuteMeOriginalsSDKConfig
}

export type OnPersist = (persistData: PersistData) => void | Noop

export type MuteMeOriginalsSDKEvent = ButtonPressEvent | 'DEVICE_CONNECTION_CHANGE'

export type OnMuteMeOriginalsSDKEvent = (...args: FnArgs) => void | Noop

export type FnArgs<TEvent = MuteMeOriginalsSDKEvent> = TEvent extends 'DEVICE_CONNECTION_CHANGE'
  ? [event: 'DEVICE_CONNECTION_CHANGE', meta: { connectedDevices: ConnectedDeviceProps[] }]
  : TEvent extends ButtonPressEvent
  ? [event: ButtonPressEvent, meta: { buttonId: string }]
  : never
