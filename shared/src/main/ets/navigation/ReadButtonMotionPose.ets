export interface ReadButtonMotionRect {
  x: number
  y: number
  width: number
  height: number
  radius: number | BorderRadiuses
}

export interface ReadButtonMotionPose extends ReadButtonMotionRect {
  readerOpacity: number
  artworkOpacity: number
}

function clampUnit(value: number): number {
  return Math.min(1, Math.max(0, value))
}

function corners(radius: number | BorderRadiuses): BorderRadiuses {
  return typeof radius === 'number'
    ? { topLeft: radius, topRight: radius, bottomLeft: radius, bottomRight: radius }
    : radius
}

/**
 * Koma ReadButtonTransition grows the capsule at its own aspect ratio before
 * the longer growth axis catches up. The reader gives way to the button *in*
 * the return flight, leaving the final part of the motion to the button.
 * Coordinates are measured by the host. The style and leaf layout are not.
 */
export function readButtonMotionPose(button: ReadButtonMotionRect, reader: ReadButtonMotionRect,
  progress: number, cornerProgress: number, opening: boolean, readerLoading: boolean): ReadButtonMotionPose {
  const growX = Math.max(0, reader.width / button.width - 1)
  const growY = Math.max(0, reader.height / button.height - 1)
  const ratio = Math.min(growX, growY) / Math.max(0.001, growX, growY)
  const long = progress * (ratio + (1 - ratio) * progress * progress)
  const x = growX > growY ? long : progress
  const y = growY > growX ? long : progress
  const width = button.width + (reader.width - button.width) * x
  const height = button.height + (reader.height - button.height) * y
  const nearX = Math.max(0, Math.min(button.x - reader.x, reader.x + reader.width - button.x - button.width))
  const nearY = Math.max(0, Math.min(button.y - reader.y, reader.y + reader.height - button.y - button.height))
  const near = Math.min(nearX * x, nearY * y)
  const clearance = Math.min(nearX, nearY)
  const limit = Math.min(width, height) / 2
  const corner = (from: number, to: number): number => {
    return Math.min(limit, Math.max(0, from + near + (to - from - clearance) * cornerProgress))
  }
  const source = corners(button.radius)
  const screen = corners(reader.radius)
  const radius: BorderRadiuses = {
    topLeft: corner(Number(source.topLeft), Number(screen.topLeft)),
    topRight: corner(Number(source.topRight), Number(screen.topRight)),
    bottomLeft: corner(Number(source.bottomLeft), Number(screen.bottomLeft)),
    bottomRight: corner(Number(source.bottomRight), Number(screen.bottomRight)),
  }
  const revealStart = 0.30
  const readerOpacity = clampUnit((progress - revealStart) / (opening ? 0.44 : 0.36))
  return {
    x: button.x + (reader.x - button.x) * x,
    y: button.y + (reader.y - button.y) * y,
    width: width,
    height: height,
    radius: radius,
    readerOpacity: readerOpacity,
    // Keep the loading label from crossing the growing button label. The reader
    // still begins its reveal at the same point of the same geometry flight.
    artworkOpacity: readerLoading ? clampUnit((revealStart - progress) / 0.14) : 1 - readerOpacity,
  }
}
