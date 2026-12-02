export interface DownloadMenuAction {
  label: ResourceStr
  action?: () => void
  children?: DownloadMenuAction[]
}

@ComponentV2
export struct DownloadActionMenu {
  @Require @Param actions: DownloadMenuAction[]

  @Builder
  private Children(item: DownloadMenuAction) {
    Menu() {
      ForEach(item.children ?? [], (choice: DownloadMenuAction) => {
        MenuItem({ content: choice.label }).onClick(() => { choice.action?.() })
      })
    }
  }

  build() {
    Menu() {
      ForEach(this.actions, (item: DownloadMenuAction) => {
        if (item.children !== undefined) {
          // ArkUI calls the child builder later. Keep it on the live menu component, as in Koma.
          MenuItem({ content: item.label, builder: () => { this.Children(item) } })
        } else {
          MenuItem({ content: item.label }).onClick(() => { item.action?.() })
        }
      })
    }
    .subMenuExpandingMode(SubMenuExpandingMode.STACK_EXPAND)
  }
}
