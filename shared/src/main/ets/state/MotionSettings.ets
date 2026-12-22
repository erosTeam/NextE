import { AppStorageV2, curves } from '@kit.ArkUI'

/**
 * "动画速度" is one of three profiles that scale transition and feedback duration; it never changes the
 * reader's own page turning, the download flow, double-tap handling or system controls (Koma AppMotion
 * comment). The coefficients and the separate duration/delay scaling are taken verbatim from Koma's
 * AppMotion: `duration(ms)` scales by durationFactor, `delay(ms)` by staggerFactor (not both).
 */
export enum AnimationSpeed {
  ELEGANT = 'elegant',
  BALANCED = 'balanced',
  FAST = 'fast',
}

/** A layout switch mode; the same choice drives column/cover/list change stagger on the list. */
export type LayoutMotionMode = 'staggered' | 'synchronized' | 'off'

/**
 * Resolve any persisted value to a valid LayoutMotionMode. Legacy/unknown values fall back to the
 * default (staggered) so a missing key never disables motion for existing users.
 */
export function normalizedLayoutMotion(value: string): LayoutMotionMode {
  if (value === 'synchronized' || value === 'off') {
    return value
  }
  return 'staggered'
}

export function normalizedAnimationSpeed(value: string): AnimationSpeed {
  if (value === AnimationSpeed.ELEGANT || value === AnimationSpeed.FAST) {
    return value as AnimationSpeed
  }
  return AnimationSpeed.BALANCED
}

/**
 * Reactive motion preferences shared by every list surface. Written only through MotionSettings so
 * persistence and the reactive copy stay in step. There is no separate stagger-gap preference: Koma
 * fixes the per-rank step at 22 ms and only the speed profile's staggerFactor scales it.
 */
@ObservedV2
export class MotionSettingsState {
  @Trace speed: AnimationSpeed = AnimationSpeed.BALANCED
  @Trace layoutMotion: LayoutMotionMode = 'staggered'
}

const MOTION_SETTINGS_KEY: string = 'v2_motionSettings'

export function connectMotionSettings(): MotionSettingsState {
  return AppStorageV2.connect(MotionSettingsState, MOTION_SETTINGS_KEY, () => new MotionSettingsState())!
}

/** The fixed per-rank stagger step (ms) from Koma's LibraryGridMotion.play(); only the profile scales it. */
export const MOTION_STAGGER_STEP_MS: number = 22
/** Koma bounds the staggered start groups at index 10 (up to 11 start transactions). */
export const MOTION_STAGGER_MAX_RANK: number = 10

/**
 * The resolved motion profile for one operation. Read once at the start of a transition rather than
 * per frame, so a speed change mid-animation does not jump an already-running spring.
 */
export class AppMotionProfile {
  readonly durationFactor: number
  readonly staggerFactor: number
  readonly response: number
  readonly damping: number

  constructor(durationFactor: number, staggerFactor: number, response: number, damping: number) {
    this.durationFactor = durationFactor
    this.staggerFactor = staggerFactor
    this.response = response
    this.damping = damping
  }

  /** Scale a nominal duration (ms) by the current speed profile. */
  duration(ms: number): number {
    return Math.round(ms * this.durationFactor)
  }

  /** Scale a nominal delay (ms) by the stagger factor alone, as Koma's AppMotion.delay does. */
  delay(ms: number): number {
    return Math.round(ms * this.staggerFactor)
  }
}

const ELEGANT: AppMotionProfile = new AppMotionProfile(1.28, 1.18, 0.62, 0.86)
const BALANCED: AppMotionProfile = new AppMotionProfile(1, 1, 0.50, 0.84)
const FAST: AppMotionProfile = new AppMotionProfile(0.72, 0.68, 0.36, 0.88)

/** Current resolved motion profile; reads the reactive settings so a change applies to the next run. */
export function appMotion(): AppMotionProfile {
  const speed: AnimationSpeed = connectMotionSettings().speed
  if (speed === AnimationSpeed.ELEGANT) {
    return ELEGANT
  }
  if (speed === AnimationSpeed.FAST) {
    return FAST
  }
  return BALANCED
}

/**
 * Shared motion behavior for the continuous list reorder (GalleryListReorderState). The layout switch
 * mode decides how the moving items start:
 *
 *  - staggered: each item starts after its neighbour (delay = boundedRank * 22 ms, scaled by staggerFactor).
 *  - synchronized: every item starts together with no delay.
 *  - off: no motion at all (items go straight to their final position).
 *
 * The delay is keyed by the item's rank within this reorder batch, not its scroll position, so a
 * recycled or pre-mounted off-screen item never replays an animation when it scrolls back into view.
 */
export class MotionPolicy {
  static animated(): boolean {
    return connectMotionSettings().layoutMotion !== 'off'
  }

  /** Delay for the rank within a staggered group; Koma caps the rank at 10 for one wave. */
  static delayFor(index: number): number {
    if (connectMotionSettings().layoutMotion !== 'staggered') {
      return 0
    }
    const bounded: number = Math.min(Math.max(index, 0), MOTION_STAGGER_MAX_RANK)
    return appMotion().delay(bounded * MOTION_STAGGER_STEP_MS)
  }

  /** Spring curve for the current speed profile (Koma's three-speed tuning). */
  static curve(): curves.ICurve {
    const profile: AppMotionProfile = appMotion()
    return curves.springMotion(profile.response, profile.damping)
  }

  /**
   * Reorder protection window base (ms), scaled by the speed profile. This is Koma's
   * `profile.duration(900)` in LibraryGridMotion.play(): the time the slowest spring may take, NOT
   * an entrance duration. The reorder coordinator keeps its per-item poses alive for this window so
   * the last staggered batch is not reset or interrupted early.
   */
  static duration(): number {
    return appMotion().duration(900)
  }

  /**
   * Total reorder protection window: the spring window plus the delay of the last staggered start.
   * Koma's LibraryGridMotion.play() passes the same shape to beginAppMotion
   * (`profile.duration(900) + profile.delay(last * 22)`), where last is the capped rank. `count` is
   * the number of movers; the last rank is min(count - 1, 10).
   */
  static totalWindowMs(count: number): number {
    const profile: AppMotionProfile = appMotion()
    if (connectMotionSettings().layoutMotion !== 'staggered') {
      return profile.duration(900)
    }
    const last: number = Math.min(Math.max(count - 1, 0), MOTION_STAGGER_MAX_RANK)
    return profile.duration(900) + profile.delay(last * MOTION_STAGGER_STEP_MS)
  }
}
