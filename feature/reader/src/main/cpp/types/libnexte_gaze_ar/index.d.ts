// Matches the exports registered by gaze_ar_tracker.cpp.
export interface GazeArNativeSample {
  hasFace: boolean
  headPitchDeg: number
  eyeUp: number
  eyeDown: number
  eyeLeft: number
  eyeRight: number
  qx: number
  qy: number
  qz: number
  qw: number
  frameSequence: number
  lossSequence: number
  status: number
}

export function isSupported(): number
export function start(): number
export function readSample(): GazeArNativeSample
export function stop(): void
