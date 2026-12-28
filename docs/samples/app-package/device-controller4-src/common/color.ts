// Example usage:
// const colorArray = rgbStringToRgbArray('#FF5733')
// console.log(`making a colorArray`, { colorArray })
export const rgbStringToRgbArray = (rgbString: string) => {
  // Step 1: Validation
  if (!/^#[0-9a-fA-F]{6}$/.test(rgbString)) {
    throw new Error('Invalid hex color')
  }

  // Step 2: Parsing
  const rHex = rgbString.slice(1, 3)
  const gHex = rgbString.slice(3, 5)
  const bHex = rgbString.slice(5, 7)

  // Step 3: Conversion
  const r = parseInt(rHex, 16)
  const g = parseInt(gHex, 16)
  const b = parseInt(bHex, 16)

  // Step 4: Array Creation
  const rArray = r & 0xff
  const gArray = g & 0xff
  const bArray = b & 0xff

  return [rArray, gArray, bArray]
}

// Example usage:
// const randomHexColor = generateRandomHexColor()
// console.log(randomHexColor)
export const generateRandomHexColor = () => {
  // Step 1: Random Number Generation
  const r = Math.floor(Math.random() * 256)
  const g = Math.floor(Math.random() * 256)
  const b = Math.floor(Math.random() * 256)

  // Step 2: Conversion to Hexadecimal
  const rHex = r.toString(16)
  const gHex = g.toString(16)
  const bHex = b.toString(16)

  // Step 3: Formatting
  const hexColor = '#' + rHex.padStart(2, '0') + gHex.padStart(2, '0') + bHex.padStart(2, '0')

  return hexColor
}

function rgbToHsl(r: number, g: number, b: number) {
  // Step 1: Normalization
  r /= 255
  g /= 255
  b /= 255

  // Step 2: Finding Min, Max, and Delta
  const max = Math.max(r, g, b)
  const min = Math.min(r, g, b)
  const delta = max - min

  // Initialize H, S, L variables
  let h, s, l

  // Step 3: Calculating Hue
  if (delta === 0) {
    h = 0
  } else if (max === r) {
    h = ((g - b) / delta) % 6
  } else if (max === g) {
    h = (b - r) / delta + 2
  } else {
    h = (r - g) / delta + 4
  }
  h = Math.round(h * 60)
  if (h < 0) h += 360

  // Step 4: Calculating Lightness
  l = (max + min) / 2

  // Step 5: Calculating Saturation
  s = delta === 0 ? 0 : delta / (1 - Math.abs(2 * l - 1))

  // Step 6: Scaling HSL
  s = +(s * 100).toFixed(1)
  l = +(l * 100).toFixed(1)

  return [h, s, l]
}

function hslToRgb(h: number, s: number, l: number) {
  l /= 100
  const a = (s * Math.min(l, 1 - l)) / 100
  const f = (n: number) => {
    const k = (n + h / 30) % 12
    const color = l - a * Math.max(Math.min(k - 3, 9 - k, 1), -1)
    return Math.round(255 * color)
  }
  return [f(0), f(8), f(4)]
}

// Example usage:
// const gradientColors = generateBrightnessGradient('#FF0000')
// console.log(gradientColors)
export const generateBrightnessGradient = (rgbString: string, numSteps: number) => {
  // Step 1: convert to hsl
  const [r, g, b] = rgbStringToRgbArray(rgbString)
  const [h, s, l] = rgbToHsl(r, g, b)

  // Step 2: Validation
  if (h < 0 || h > 360 || s < 0 || s > 100 || l < 0 || l > 100) {
    throw new Error('Invalid HSL values')
  }
  if (numSteps < 1) {
    throw new Error('Invalid step size')
  }

  // Step 3: Color Generation and Step 5: Array Population
  const colorArray = []
  const stepSize = 40 / (numSteps / 2)
  for (let lightness = 50; lightness >= 10; lightness -= stepSize) {
    const [r, g, b] = hslToRgb(h, s, lightness)

    // Step 4: Conversion to Hexadecimal
    const hexColor = `#${((1 << 24) + (r << 16) + (g << 8) + b).toString(16).slice(1)}`

    colorArray.push(hexColor)
  }

  // Step 6: Return Result
  return [...colorArray, ...colorArray.reverse()]
}

export const generateHueGradient = (rgbString: string, numSteps: number) => {
  // Step 1: convert to hsl
  const [r, g, b] = rgbStringToRgbArray(rgbString)
  const [h, s, l] = rgbToHsl(r, g, b)

  // Step 2: Validation
  if (h < 0 || h > 360 || s < 0 || s > 100 || l < 0 || l > 100) {
    throw new Error('Invalid HSL values')
  }

  // Step 3: Color Generation and Step 5: Array Population
  const colorArray = []
  const stepSize = 360 / numSteps
  for (let hue = 0; hue <= 360; hue += stepSize) {
    const [r, g, b] = hslToRgb(hue, s, l)

    // Step 4: Conversion to Hexadecimal
    const hexColor = `#${((1 << 24) + (r << 16) + (g << 8) + b).toString(16).slice(1)}`

    colorArray.push(hexColor)
  }

  // Step 6: Return Result
  return colorArray
}

export const generateBrightColor = (rgbString: string, numSteps: number) => {
  const colorArray = []
  for (let i = 0; i < numSteps; i++) {
    colorArray.push(rgbString)
  }

  return colorArray
}

export const generateDimColor = (rgbString: string, numSteps: number, divisor = 10) => {
  const [r, g, b] = rgbStringToRgbArray(rgbString)
  const [h, s, l] = rgbToHsl(r, g, b)

  const colorArray = []
  const dimRgb = hslToRgb(h, s, l / divisor)
  const dimRgbString = `#${((1 << 24) + (dimRgb[0] << 16) + (dimRgb[1] << 8) + dimRgb[2])
    .toString(16)
    .slice(1)}`
  for (let i = 0; i < numSteps; i++) {
    colorArray.push(dimRgbString)
  }

  return colorArray
}
