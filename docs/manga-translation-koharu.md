# 在 NextE 使用 Koharu

使用 [Koharu HTTP 服务版](https://github.com/perennialtech/koharu)。在 Koharu 配置翻译引擎，由它识别、翻译并排版，NextE 显示译图。

## 部署服务

在 Linux x86-64 主机上准备 Docker、NVIDIA 驱动和 NVIDIA Container Toolkit。按服务版仓库的部署说明启动容器。使用 Docker Compose 时，在服务版仓库根目录运行：

```bash
docker compose up -d
docker compose logs -f koharu
```

上游 Compose 默认只监听服务器本机的 8080 端口。给手机使用时，在前面配置可访问的 HTTPS 反向代理和访问控制。NextE 支持给代理发送 Bearer 令牌。请按服务版的说明配置翻译引擎，保留模型缓存卷。首次译图前可能需要下载模型。

## 在 NextE 中连接

1. 在漫画翻译设置的「翻译方式」里选择「Koharu」。
2. 填写手机能访问的服务根地址。局域网示例为 `http://192.168.1.100:8080`。使用 Bearer 令牌时，填写 HTTPS 地址。
3. 点「检查连接」。NextE 读取服务公开的接口说明，不上传漫画图片。
4. 选择目标语言。在阅读器中翻译一张 PNG、JPEG 或 WebP 漫画页，确认服务能完成整页翻译。

请确认你信任填写的服务地址。Koharu 会接收漫画原图，后续发送给翻译提供方的数据取决于服务配置。连接检查通过表示接口可访问，实际试译还需要服务模型和翻译引擎正常运行。

## English

Use the [Koharu HTTP server](https://github.com/perennialtech/koharu). Follow its deployment instructions to start it on a supported host and configure its translation engines. The Compose configuration binds port 8080 to the server's loopback interface. For phone access, put an HTTPS reverse proxy with access control in front of it. NextE supports an optional Bearer token over HTTPS.

In NextE, select **Koharu** under **Translation method**. Enter the server URL reachable from the phone, check the connection, and choose a target language. Check the setup with a PNG, JPEG or WebP manga page. Checking the connection reads the server's API description without uploading a page.

NextE sends the page image and target language to the server. Koharu handles the complete translation workflow and returns the rendered page. Data sent onward to a translation provider depends on the server's configuration.
