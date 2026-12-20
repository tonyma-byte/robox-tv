<div align="center">
  <img src="android/app/src/main/res/drawable-xhdpi/icon.png" alt="robox" width="76">
  <h1>robox TV</h1>
  <p>用遥控器浏览自己的片库与直播频道。</p>
  <p>
    <a href="https://github.com/tonyma-byte/robox-tv/releases/latest"><strong>下载 APK</strong></a> ·
    <a href="#开始使用">开始使用</a> ·
    <a href="#界面">界面预览</a> ·
    <a href="docs/BUILD.md">从源码构建</a> ·
    <a href="CHANGELOG.md">更新记录</a>
  </p>
  <p>Android TV 8.0+ &nbsp; · &nbsp; Google TV &nbsp; · &nbsp; ARM64 / ARM32 &nbsp; · &nbsp; GPL-3.0</p>
</div>

![首页轮播与下一行片单](docs/screenshots/home.jpg)

**首次启动没有片源。** robox TV 不提供订阅地址、频道、示例片库或解析插件。截图使用外部测试数据展示界面，安装包不含这些内容。

## 开始使用

| 设备 | 安装包 |
| --- | --- |
| 64 位 ARM 电视或盒子，优先选择 | [下载 ARM64 · arm64-v8a](https://github.com/tonyma-byte/robox-tv/releases/latest/download/robox-tv-arm64-v8a.apk) |
| 运行 32 位 Android 的 ARM 设备 | [下载 ARM32 · armeabi-v7a](https://github.com/tonyma-byte/robox-tv/releases/latest/download/robox-tv-armeabi-v7a.apk) |

1. 将对应的 APK 安装到电视。若 64 位处理器运行的是 32 位系统，请选 ARM32。
2. 打开应用，选择「输入订阅地址」或「扫码配置」。扫码时请让手机与电视接入同一可信局域网，手机扫码后粘贴自己的地址并发送。
3. 验证成功后，应用会保存订阅。点播和直播可分别设置，重启时连接失败会保留上次有效地址。更换地址请进入「设置 → 订阅地址」。

支持 HTTP(S) 地址指向的 CMS JSON、兼容 TVBox 配置中的 HTTP 站点（类型 1、4）、`lives`、M3U 和分组 TXT。多站点可聚合浏览或单独选站。仅含 CSP、依赖外部解析器或要求网盘授权插件的站点无法直接使用。请使用有权访问的内容。

## 界面

| 按订阅分类浏览 | 遥控器移动焦点 |
| :---: | :---: |
| ![剧集页的横版背景和片单](docs/screenshots/series.jpg) | ![选中卡片展开，下一行继续显示](docs/screenshots/rows.jpg) |
| **中文、拼音和首字母搜索** | **片单排序与显隐** |
| ![遥控器键盘和拼音候选](docs/screenshots/pinyin.jpg) | ![每个页面可独立调整片单](docs/screenshots/shelves.jpg) |

<details>
<summary>查看全新安装后的首屏</summary>

![首次启动只有手动输入和扫码配置两个入口](docs/screenshots/setup.png)

</details>

## 遥控器与播放

- **浏览**　顶部按左右键直接切页。首页按下进入大卡，再按下进入片单。栏目来自当前订阅，可在「设置 → 片单管理」调整顺序或隐藏。
- **搜索**　支持中文、拼音、首字母和英文。输入时先匹配本地片名，提交后查询订阅站点。
- **播放**　全屏优先使用 SurfaceView。短按右键前进 10 秒，长按分档加速，松开恢复。支持续播、收藏和自动播放下一集。
- **故障恢复**　解码失败时先尝试可用的备用解码器或较低清晰度轨道，再尝试同片同集的其他线路。可用性取决于设备和订阅返回的资源。

## 数据与网络

- 订阅、收藏、播放进度和片单偏好保存在应用本地。清除数据或卸载会移除这些记录。
- 扫码时，电视在局域网临时开启 HTTP 页面。成功、退出、转入后台或 5 分钟超时后关闭。传输未加密，请仅在可信网络使用。
- 默认使用订阅提供的图片。手动开启「高级设置 → 高清海报 · TVmaze」后，部分剧集会用剧名向 [TVmaze](https://www.tvmaze.com/api) 查询剧照。该查询不携带订阅地址或请求头。元数据按 [CC BY-SA](https://creativecommons.org/licenses/by-sa/4.0/) 使用，作品图片归各自权利人所有。

## 来源与许可

基于 [修狗 TV v1.5.1](https://github.com/qfw66/xiugou-tv/tree/v1.5.1) 改造。沿用桌面项目的图标、数据模型、片名匹配和部分网络工具，针对电视重做导航、焦点、遥控器输入和 Android 播放接入。顶部选中样式和首页大卡布局参考 Netflix 电视端的交互设计。本项目独立开发，与 Netflix 无关联。

界面使用 Flutter，播放器使用 [AndroidX Media3](https://github.com/androidx/media)，局域网配置二维码使用 [ZXing](https://github.com/zxing/zxing)，中文候选字表来自[雾凇拼音](https://github.com/iDvel/rime-ice)。详见 [GPL-3.0](LICENSE) 和[第三方说明](licenses/ATTRIBUTION.txt)。
