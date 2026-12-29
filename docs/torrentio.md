# Torrentio BT 播放（实验功能）

在影片详情页点 **Torrentio**。确认电影或剧集，剧集需填写季和集。按片名查询后从 Cinemeta 候选中核对年份，或直接输入 IMDb 编号（例如开放短片 Big Buck Bunny 的 tt1254207）。点击片源开始连接。配置区可替换为 torrentio.strem.fun 的 HTTPS manifest.json 地址，仅当前页面生效。只识别 BT 结果，不处理 Debrid 直链。

查询片名会访问 Cinemeta，查询片源会把 IMDb 编号和季集信息发给 Torrentio。选源后，设备通过 libtorrent 连接其他节点，节点可看到你的 IP，并可能产生上传流量。请仅播放有权使用的内容。建议用 Wi-Fi，留出足够存储空间，当前没有固定缓存上限。

- 一次一个任务。等待元数据最多 60 秒，可取消。连接速度取决于网络、DHT、tracker 和可用节点数。
- 有文件编号时严格匹配。无编号的电影取最大视频，剧集有多个视频且未标明编号时拒绝猜测。
- 通过随机路径的本地回环 HTTP 服务给原生播放器提供已验证的分片。退出播放时关闭任务并尝试删除临时目录。强制结束进程可能遗留系统临时文件。
- BT 播放不写入普通影片续播记录。没有后台任务管理或独立字幕插件。
- iOS 需要真机 arm64 构建和自行签名。模拟器没有可用的 BT 库。构建需要 curl 和网络，原生依赖与校验值见 third_party/libtorrent_dart。

运行 `flutter test test/torrentio_test.dart test/bt_stream_test.dart` 可检查协议解析、双节点磁力链接传输、跨分片读取及范围错误处理。
