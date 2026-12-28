import { MakeRunnerProcess } from '../common/MakeRunnerProcess'
import { RunnerId } from './match'

const runner = MakeRunnerProcess('discovery-runner')
let onRequired: (runners: RunnerId[]) => void = () => {}
let lastSnapshot: string | null = null
runner.onMessage((message, resolve) => {
  if (message.type === 'requiredRunners') {
    const snapshot = JSON.stringify(message.runners)
    if (snapshot !== lastSnapshot) {
      lastSnapshot = snapshot
      onRequired(message.runners)
    }
  } else resolve(message.result)
})

export const DeviceDiscovery = {
  start: (callback: typeof onRequired) => {
    onRequired = callback
    lastSnapshot = null
    runner.setRequired(true)
    return runner.sendToRunner({ type: 'init', payload: { config: {} } })
  },
  stop: runner.kill,
  suspend: () => runner.sendToRunner({ type: 'suspend' }),
  resume: () => runner.sendToRunner({ type: 'resume' }),
  onCrash: runner.onCrash,
  restartController: runner.restartRunnerProcess,
  getDebugState: () => ({ controller: 'device-discovery', ...runner.getDebugState() })
}
