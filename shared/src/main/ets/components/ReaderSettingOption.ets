/** Long press edits the shortcut. The wrapped native row still owns taps, sliders and menus. */
@ComponentV2
export struct ReaderSettingOption {
  @Require @Param settingKey: string
  @Param favoriteList: boolean = false
  @Param longPressEnabled: boolean = false
  @Event onFavorite: (key: string) => void = () => {}
  @BuilderParam content: () => void

  build() {
    Column() { this.content() }
      .width('100%')
      .id((this.favoriteList ? 'reader-favorite-' : 'reader-setting-') + this.settingKey)
      .priorityGesture(LongPressGesture({ repeat: false })
        .onAction((): void => { this.onFavorite(this.settingKey) }))
      .onGestureJudgeBegin((gesture: GestureInfo): GestureJudgeResult =>
        !this.longPressEnabled && gesture.type === GestureControl.GestureType.LONG_PRESS_GESTURE
          ? GestureJudgeResult.REJECT : GestureJudgeResult.CONTINUE)
  }
}
