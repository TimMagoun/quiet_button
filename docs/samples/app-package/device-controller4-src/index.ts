import { MakeEventEmitter } from './common/MakeEventEmitter'
import { MakeLogger, onLog } from './common/MakeLogger'
import { MuteMeClickProcess, MuteMeOriginalsProcess } from './processes'
import MuteMeClickSDK from './sdks/MuteMeClick/mainThread'
import MuteMeOriginalsSDK from './sdks/MuteMeOriginals/mainThread'
import { ConnectedDeviceProps } from './sdks/MuteMeOriginals/types'
import { ButtonPressEvent, OnCrash } from './types'

export { DeviceDiscovery } from './discovery'

const log = MakeLogger('index')

const [onCrash, emitCrash] = MakeEventEmitter<OnCrash>()

MuteMeOriginalsProcess.onCrash(emitCrash)
MuteMeClickProcess.onCrash(emitCrash)

const simulateCrash = () => {
  MuteMeOriginalsProcess.simulateCrash()
  MuteMeClickProcess.simulateCrash()
  return true
}

const kill = async (): Promise<void> => {
  await Promise.all([MuteMeOriginalsProcess.kill(), MuteMeClickProcess.kill()])
}

const restartController = () => {
  MuteMeOriginalsProcess.restartRunnerProcess()
  MuteMeClickProcess.restartRunnerProcess()
  return true
}

const suspend = () => {
  MuteMeOriginalsSDK.suspend()
  MuteMeClickSDK.suspend()
}

const resume = () => {
  MuteMeOriginalsSDK.resume()
  MuteMeClickSDK.resume()
}

const setDevicePresence = ({ originals, click }: { originals: boolean; click: boolean }) => {
  MuteMeOriginalsProcess.setRequired(originals)
  MuteMeClickProcess.setRequired(click)
}

const getDebugState = () => ({
  controller: 'device-controller4',
  active:
    MuteMeOriginalsProcess.getDebugState().active || MuteMeClickProcess.getDebugState().active,
  runners: [MuteMeOriginalsProcess.getDebugState(), MuteMeClickProcess.getDebugState()]
})

log('initialized controller yo')

export default {
  kill,
  setDevicePresence,
  MuteMeOriginalsSDK,
  MuteMeClickSDK,
  onCrash,
  onLog,
  getDebugState,
  restartController,
  resume,
  simulateCrash,
  suspend
}

export type { ButtonPressEvent, ConnectedDeviceProps }
