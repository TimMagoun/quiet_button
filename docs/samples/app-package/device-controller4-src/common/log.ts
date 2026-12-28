const digits = new Intl.NumberFormat(undefined, {
  maximumFractionDigits: 1,
  minimumFractionDigits: 1
})

export const digitFormat = (num: number) => {
  const str = `+ ${digits.format(num)}`
  return str.padStart(10, ' ')
}

export const consoleColors = {
  reset: '\x1b[0m',
  bright: '\x1b[1m',
  dim: '\x1b[2m',
  underscore: '\x1b[4m',
  blink: '\x1b[5m',
  reverse: '\x1b[7m',
  hidden: '\x1b[8m',
  fg: {
    black: '\x1b[30m',
    red: '\x1b[31m',
    green: '\x1b[32m',
    yellow: '\x1b[33m',
    blue: '\x1b[34m',
    magenta: '\x1b[35m',
    cyan: '\x1b[36m',
    white: '\x1b[37m',
    crimson: '\x1b[38m', // Scarlet
    random: () => {
      const id = Math.floor(Math.random() * 256)
      return `\x1b[38;5;${id}m`
    }
  },
  bg: {
    black: '\x1b[40m',
    red: '\x1b[41m',
    green: '\x1b[42m',
    yellow: '\x1b[43m',
    blue: '\x1b[44m',
    magenta: '\x1b[45m',
    cyan: '\x1b[46m',
    white: '\x1b[47m',
    crimson: '\x1b[48m',
    random: () => {
      const id = Math.floor(Math.random() * 256)
      return `\x1b[48;5;${id}m`
    }
  }
}

export const consoleColorFromRGB = (rgbArray: number[]) => {
  const [r, g, b] = rgbArray
  return `\x1b[38;2;${r};${g};${b}m`
}

export const makeConsoleColorMap = () => {
  const colorMap = new Map<string, string>()
  const getConsoleColor = (str: string) => {
    if (colorMap.has(str)) {
      return colorMap.get(str)
    } else {
      const color = consoleColors.fg.random()
      colorMap.set(str, color)
      return color
    }
  }

  return { getConsoleColor }
}
