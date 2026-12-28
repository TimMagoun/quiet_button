import { MakeEventEmitter } from '../../common/MakeEventEmitter'
import { MuteMeOriginalsProcess as RunnerProcess } from '../../processes'
import { DeepPartial, FromRunnerMessage, StateId } from '../../types'
import { ConnectedDeviceProps, MuteMeOriginalsSDKConfig, OnMuteMeOriginalsSDKEvent } from './types'

const [onEvent, emit] = MakeEventEmitter<OnMuteMeOriginalsSDKEvent>()

// initialize the SDK
const init = (config: MuteMeOriginalsSDKConfig) => {
  return RunnerProcess.sendToRunner<Boolean>({ type: 'init', payload: { config } })
}

// update config for each state and send to connected devices
const updateStateConfig = (config: DeepPartial<MuteMeOriginalsSDKConfig>) => {
  return RunnerProcess.sendToRunner<Boolean>({ type: 'updateStateConfig', payload: { config } })
}

// set the state and send corresponding state data to connected devices
const changeState = (state: StateId) => {
  return RunnerProcess.sendToRunner<Boolean>({ type: 'changeState', payload: { state } })
}

// resend the latest state data to connected devices
const sendLast = () => {
  return RunnerProcess.sendToRunner<Boolean>({ type: 'sendLast' })
}

// send [0x00, 0x09] to connected devices
const activateBootloader = () => {
  return RunnerProcess.sendToRunner<Boolean>({ type: 'activateBootloader' })
}

// send [0x00, 0x19] to connected devices
const restartDevice = () => {
  return RunnerProcess.sendToRunner<Boolean>({ type: 'restartDevice' })
}

// send [0x00, 0x59] to connected devices
const eraseDevice = () => {
  return RunnerProcess.sendToRunner<Boolean>({ type: 'eraseDevice' })
}

// send all possible colors to connected devices in timed sequence
const testLeds = () => {
  return RunnerProcess.sendToRunner<Boolean>({ type: 'testLeds' })
}

// suspend any devices and long running processes
const suspend = () => {
  return RunnerProcess.sendToRunner<Boolean>({ type: 'suspend' })
}

// resume any suspension
const resume = () => {
  return RunnerProcess.sendToRunner<Boolean>({ type: 'resume' })
}

// get the current connected devices
const getConnectedDevices = () => {
  return RunnerProcess.sendToRunner<ConnectedDeviceProps[]>({ type: 'getConnectedDevices' })
}

// listen for events from the runner process
RunnerProcess.onMessage((message: FromRunnerMessage, resolve) => {
  const { type } = message
  switch (type) {
    case 'event':
      // this is a regular event from the runner process
      // emit it all the way to library consumers
      emit(message.event, message.meta)
      break
    default:
      // for all other messages, resolve the promise that gets created from the
      // sendToRunner function invocations above
      resolve(message.result)
      break
  }
})

export default {
  activateBootloader,
  restartDevice,
  eraseDevice,
  changeState,
  getConnectedDevices,
  init,
  onEvent,
  resume,
  sendLast,
  suspend,
  testLeds,
  updateStateConfig
}
