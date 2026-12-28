import { TaskId } from '../types'

export const MakeTaskResolver = () => {
  const resolveMap = new Map()

  const resolveTask = <T>(taskId: TaskId, result: T) => {
    const resolve = resolveMap.get(taskId)
    if (resolve) {
      resolve(result)
      resolveMap.delete(taskId)
    }
  }

  const registerTask = <T>(taskId: TaskId) =>
    new Promise<T>(resolve => {
      resolveMap.set(taskId, resolve)
    })

  // Drain all pending tasks when the runner process crashes or is restarted so
  // their Promises don't accumulate in the main process across restart cycles.
  const clearPendingTasks = () => {
    resolveMap.forEach(resolve => resolve(null))
    resolveMap.clear()
  }

  return { resolveTask, registerTask, clearPendingTasks }
}
