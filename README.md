# 轻舟数据工程 (QingzhouData)

iOS 16+ IPA，未签名构建由 GitHub Actions 产出。

## 本地抓包方案（应用内代理 + Wi-Fi 代理）

1. 首次启动：扫描动画 → 声明（每次启动都展示，点“我已了解”）→ 抓包环境配置页。
2. 配置页步骤一：点“导出证书”，安装 `QingzhouCA.mobileconfig` 描述文件，再到
   设置 → 通用 → 关于本机 → 证书信任设置，打开“轻舟数据工程 CA”的完全信任。
3. 配置页步骤二：点“打开 Wi-Fi 设置”，当前网络 → 配置代理 → 手动，
   服务器 `127.0.0.1`，端口 `8888`，存储。
4. 回到软件点“刷新检测”，两项都变绿后“进入软件”才可用。
5. 进入后“抓包”页自动运行本地代理（127.0.0.1:8888），对 CONNECT 流量做 TLS 解密
   （按域名动态签发叶证书），记录 method/host/path/大小/响应片段到 flows.jsonl。
6. 软件在后台时通过静音音频保持存活（UIBackgroundModes audio）。
7. 退出前把 Wi-Fi 代理改回“关闭”。

说明：只有走系统 HTTP 代理的连接（NSURLSession / WKWebView / 多数 SDK）会被捕获；
不走系统代理的原始 TCP/UDP 流量需要 Network Extension 扩展（另一套签名能力）。
