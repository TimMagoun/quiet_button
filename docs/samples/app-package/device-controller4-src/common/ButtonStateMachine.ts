import { ButtonPressEvent } from '../types'

const LONG_CONTACT_DELAY = 1000 // Time in ms to detect a long press
const LONG_CONTACT_CANCEL_DELAY = 3000 // Time in ms to cancel a long press
const NO_CONTACT_DELAY = 300 // Time in ms to detect a double press

type Triggers =
  | 'pressStart'
  | 'pressEnd'
  | 'longContactTimer'
  | 'longContactCancelTimer'
  | 'noContactTimer'

enum States {
  NoContact = 1,
  Contact = 2,
  LongContact = 3,
  DoubleContactDelay = 4,
  DoubleContact = 5,
  LongContactCancelled = 6 // New state
}

export const ButtonStateMachine = ({
  enableLongContact = () => true,
  enableDoubleContact = () => true,
  onButtonPressEvent: emit = (_event: ButtonPressEvent, _meta: any) => {},
  buttonId = ''
}) => {
  let buttonPressState = States.NoContact

  let longContactTimer: NodeJS.Timeout | null = null
  let longContactCancelTimer: NodeJS.Timeout | null = null
  let noContactTimer: NodeJS.Timeout | null = null

  const startLongContactTimer = () => {
    if (enableLongContact()) {
      longContactTimer = setTimeout(() => {
        longContactTimer = null
        triggerFunc('longContactTimer')
      }, LONG_CONTACT_DELAY)
    }
  }

  const startLongContactCancelTimer = () => {
    if (enableLongContact()) {
      longContactCancelTimer = setTimeout(() => {
        longContactCancelTimer = null
        triggerFunc('longContactCancelTimer')
      }, LONG_CONTACT_CANCEL_DELAY)
    }
  }

  const startNoContactTimer = () => {
    if (enableDoubleContact()) {
      noContactTimer = setTimeout(() => {
        noContactTimer = null
        triggerFunc('noContactTimer')
      }, NO_CONTACT_DELAY)
    }
  }

  const clearTimers = () => {
    if (longContactTimer) {
      clearTimeout(longContactTimer)
      longContactTimer = null
    }
    if (longContactCancelTimer) {
      clearTimeout(longContactCancelTimer)
      longContactCancelTimer = null
    }
    if (noContactTimer) {
      clearTimeout(noContactTimer)
      noContactTimer = null
    }
  }

  const changeToState = (state: States) => (buttonPressState = state)

  const triggerFunc = (trigger: Triggers) => {
    switch (buttonPressState) {
      case States.NoContact:
        if (trigger === 'pressStart') {
          startLongContactTimer()
          changeToState(States.Contact)
          emit('PRESS_START', { buttonId })
        }
        // Handle pressEnd in NoContact state
        else if (trigger === 'pressEnd') {
          emit('PRESS_END', { buttonId })
        }
        break

      case States.Contact:
        if (trigger === 'pressEnd') {
          if (longContactTimer) {
            clearTimeout(longContactTimer)
            longContactTimer = null
          }
          emit('PRESS_END', { buttonId }) // Emit PRESS_END immediately
          if (enableDoubleContact()) {
            startNoContactTimer()
            changeToState(States.DoubleContactDelay)
          } else {
            changeToState(States.NoContact)
          }
        } else if (trigger === 'longContactTimer') {
          startLongContactCancelTimer()
          changeToState(States.LongContact)
          emit('LONG_PRESS_START', { buttonId })
        }
        break

      case States.LongContact:
        if (trigger === 'pressEnd') {
          if (longContactCancelTimer) {
            clearTimeout(longContactCancelTimer)
            longContactCancelTimer = null
          }
          emit('LONG_PRESS_END', { buttonId })
          emit('PRESS_END', { buttonId }) // Emit PRESS_END for consistency
          changeToState(States.NoContact)
        } else if (trigger === 'longContactCancelTimer') {
          emit('LONG_PRESS_CANCEL', { buttonId })
          changeToState(States.LongContactCancelled)
        }
        break

      case States.LongContactCancelled:
        if (trigger === 'pressEnd') {
          emit('PRESS_END', { buttonId })
          changeToState(States.NoContact)
        }
        break

      case States.DoubleContactDelay:
        if (trigger === 'pressStart') {
          if (noContactTimer) {
            clearTimeout(noContactTimer)
            noContactTimer = null
          }
          emit('DOUBLE_PRESS_START', { buttonId })
          changeToState(States.DoubleContact)
        } else if (trigger === 'noContactTimer') {
          // Double press did not occur
          changeToState(States.NoContact)
        }
        break

      case States.DoubleContact:
        if (trigger === 'pressEnd') {
          emit('DOUBLE_PRESS_END', { buttonId })
          changeToState(States.NoContact)
        }
        break
    }
  }

  return triggerFunc
}
