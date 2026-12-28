// usb-detection's Linux backend only flags its udev thread to stop; that
// thread then closes libuv handles and destroys a mutex up to ~100ms later.
// Exiting before it finishes races process teardown and aborts (SIGABRT),
// which surfaces as a crash report on every app quit. macOS and Windows stop
// synchronously, so they exit immediately as before.
export const NATIVE_TEARDOWN_GRACE_MS = 250

let exiting = false

export const exitAfterNativeTeardown = (
  code = 0,
  platform: NodeJS.Platform = process.platform,
  exit: (code: number) => void = c => process.exit(c)
) => {
  if (exiting) return
  exiting = true
  if (platform !== 'linux') return exit(code)
  // Must not be unref'd: an idle loop would otherwise exit early, which is the race.
  setTimeout(() => exit(code), NATIVE_TEARDOWN_GRACE_MS)
}
