import { devices as getDevices, HID } from 'node-hid'

import { generateHueGradient, rgbStringToRgbArray } from '../../common/color'
import { consoleColorFromRGB, consoleColors } from '../../common/log'
import { MakeLogger } from '../../common/MakeLogger'
import { sleep } from '../../common/sleep'

const log = MakeLogger('click-test')

const supportedDevices = [
  { vendorId: 0x3603, productId: 0x0010, deviceName: 'MuteMe ENT 10' },
  { vendorId: 0x3603, productId: 0x0011, deviceName: 'MuteMe ENT 11' }
]

const main = async () => {
  const devices = getDevices()
  const clickDevice = devices.find(device => {
    const supportedDevice = supportedDevices.find(
      supportedDevice =>
        supportedDevice.vendorId == device.vendorId &&
        supportedDevice.productId == device.productId &&
        ['MuteMe Click'].includes(device.product)
    )
    return supportedDevice
  })
  log('connected to device', clickDevice)
  const clickHid = new HID(clickDevice.path)
  //@ts-ignore -- for some reason this type is boolean but it needs a number
  clickHid.setNonBlocking(1)
  clickHid.on('data', (data: Buffer) => {
    log(consoleColors.fg.blue, `RD`, data, consoleColors.reset)
  })

  // comment this block out to stop writes
  {
    const colors = generateHueGradient('#ff0000', 100)
    const start = Math.floor(Math.random() * colors.length)
    let count = 0

    // eslint-disable-next-line no-constant-condition
    while (true) {
      const index = (start + count) % colors.length
      const report = [0x00]
      const rgbArray = rgbStringToRgbArray(colors[index])
      const fn = [0x00]
      const extra = [0x00]
      const data = [...report, ...rgbArray, ...rgbArray, ...fn, ...extra]
      try {
        clickHid.write(data)
        log(consoleColorFromRGB(rgbArray), `WR`, Buffer.from(data), consoleColors.reset)
      } catch (error) {
        log.error(`couldn't write to device`)
      }

      await sleep(10)
      count++
    }
  }
}

main()
