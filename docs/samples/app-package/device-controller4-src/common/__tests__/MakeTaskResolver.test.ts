import { describe, expect, it } from 'vitest'

import { MakeTaskResolver } from '../MakeTaskResolver'

describe('MakeTaskResolver', () => {
  it('resolves a registered task with the given result', async () => {
    const { registerTask, resolveTask } = MakeTaskResolver()
    const promise = registerTask<string>('task-1')
    resolveTask('task-1', 'hello')
    await expect(promise).resolves.toBe('hello')
  })

  it('resolveTask with unknown ID is a no-op', () => {
    const { resolveTask } = MakeTaskResolver()
    expect(() => resolveTask('nonexistent-id', 'value')).not.toThrow()
  })

  it('clearPendingTasks resolves all pending promises with null', async () => {
    const { registerTask, clearPendingTasks } = MakeTaskResolver()
    const p1 = registerTask('task-1')
    const p2 = registerTask('task-2')
    clearPendingTasks()
    await expect(p1).resolves.toBeNull()
    await expect(p2).resolves.toBeNull()
  })

  it('clearPendingTasks on an empty map does not throw', () => {
    const { clearPendingTasks } = MakeTaskResolver()
    expect(() => clearPendingTasks()).not.toThrow()
  })

  it('new tasks can be registered and resolved after clearPendingTasks', async () => {
    const { registerTask, resolveTask, clearPendingTasks } = MakeTaskResolver()
    const p1 = registerTask('task-1')
    clearPendingTasks()
    await p1

    const p2 = registerTask<number>('task-2')
    resolveTask('task-2', 42)
    await expect(p2).resolves.toBe(42)
  })
})
