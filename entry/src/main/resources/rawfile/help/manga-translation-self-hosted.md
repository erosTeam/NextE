# 在 NextE 使用 Manga Translator UI

使用 [Manga Translator UI 官方版](https://github.com/hgmzhn/manga-translator-ui/releases/latest) 的 Web 服务。Manga Translator UI 负责识别、翻译和排版，NextE 显示译图。

1. 按 [上游 Web 部署说明](https://github.com/hgmzhn/manga-translator-ui/blob/main/doc/CLI_USAGE.md) 启动服务，在管理后台设置默认翻译器、模型和密钥，先用网页试译一页。
2. 在 NextE 的漫画翻译设置中，选择「翻译方式 → Manga Translator UI」。填写手机能访问的服务地址和 Web 账号。
3. 检查连接，选择目标语言。打开漫画后，可从阅读器菜单翻译当前页。

连接检查只验证登录和接口。试译时原图会发送给填写的服务，后续发给谁取决于服务端配置。如需从互联网访问，请使用 HTTPS。

旧配置会保留已保存的地址和账号。以前使用兼容镜像的用户，需要切换到官方 Web 服务，并在服务端选好翻译模型。

## English

Start the [official Manga Translator UI Web server](https://github.com/hgmzhn/manga-translator-ui/blob/main/doc/en/CLI_USAGE.md). Set its default translator and model in the server settings, then try a page in the Web interface.

In NextE, choose **Manga Translator UI** in Manga translation settings. Enter the server URL and Web account, check the connection, and select a target language. The server translates and renders the page.

NextE retains the URL and account from existing configurations. If you used the compatibility image, switch to the official Web server and set up its translator there. Use HTTPS for internet access.
