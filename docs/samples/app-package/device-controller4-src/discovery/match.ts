export type RunnerId = 'originals1' | 'originals2' | 'originals3' | 'originals4' | 'click1'

export type HidDevice = { vendorId: number; productId: number; product?: string }
export type SerialDevice = {
  path: string
  vendorId?: string
  productId?: string
  manufacturer?: string
  serialNumber?: string
  pnpId?: string
}

// Match the existing SDK routing. The three reserved Click SDKs deliberately
// have no discovery route. Original controller4 handles serial MuteSync devices.
export const requiredRunners = (
  hid: HidDevice[],
  ports: SerialDevice[],
  platform: NodeJS.Platform
): RunnerId[] => {
  const required = new Set<RunnerId>()
  for (const device of hid) {
    const { vendorId: vid, productId: pid, product } = device
    const isClick = product === 'MuteMe Click'
    if (vid === 0x3603) {
      if ([5, 6].includes(pid) && (platform === 'linux' || isClick)) required.add('click1')
      if (
        [1, 5, 6, 7, 0x10, 0x11].includes(pid) &&
        (platform === 'linux' ? ![5, 6].includes(pid) : !isClick)
      )
        required.add('originals1')
      if ([2, 3, 4, 0x12, 0x13, 0x14].includes(pid) && !isClick) required.add('originals2')
      if ([0x15, 0x16, 0x17].includes(pid) && !isClick) required.add('originals3')
    }
    if (
      !isClick &&
      ((vid === 0x16c0 && pid === 0x27db) || (vid === 0x20a0 && [0x42da, 0x42db].includes(pid)))
    )
      required.add('originals3')
  }
  const normalize = (value?: string) => (value || '').trim().toLowerCase()
  const serialPresent = ports.some(port => {
    if (platform === 'darwin')
      return normalize(port.manufacturer).includes('commutesync') && !!port.serialNumber
    // The serial SDK performs its existing PowerShell identity confirmation
    // before opening a Windows Silicon Labs candidate.
    if (platform === 'win32') return !!port.manufacturer?.includes('Silicon')
    const vidPid = normalize(port.vendorId) === '10c4' && normalize(port.productId) === 'ea60'
    const brand =
      normalize(port.manufacturer).includes('commutesync') ||
      normalize(port.serialNumber).includes('mutesync')
    const pnp = normalize(port.pnpId)
    return (
      (vidPid || brand || (pnp.includes('10c4') && pnp.includes('ea60'))) &&
      /\/dev\/tty(USB|ACM)/i.test(port.path)
    )
  })
  if (serialPresent) required.add('originals4')
  return [...required].sort()
}
