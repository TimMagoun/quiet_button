export const MakeEventEmitter = <T extends (...args: any[]) => void>() => {
  const listeners: T[] = []

  const onEvent = (listener: T) => {
    listeners.push(listener)
  }

  const emit = (...args: any[]) => {
    listeners.forEach(listener => listener(...args))
  }

  return [onEvent, emit as T] as const
}
