<div align="center">
  <img src="android/app/src/main/res/drawable-xhdpi/icon.png" alt="robox" width="60">
  <h1>robox TV</h1>
  <p><strong>上下逛分类，左右挑片。</strong></p>
  <p>为 Android TV 和 Google TV 设计的极简播放器</p>
  <p>
    <a href="https://github.com/tonyma-byte/robox-tv/releases/latest/download/robox-tv-arm64-v8a.apk"><strong>下载 ARM64</strong></a>　·　
    <a href="https://github.com/tonyma-byte/robox-tv/releases/latest/download/robox-tv-armeabi-v7a.apk">下载 ARM32</a>　·　
    <a href="#开始使用">导入订阅</a>　·　
    <a href="https://github.com/tonyma-byte/robox-tv/releases">版本记录</a>
  </p>
</div>

![robox TV 首页，横版轮播大卡下方露出「正在热播」片单](docs/screenshots/home.jpg)

首页留给一张横版大海报。画面在左下角渐暗，片名清晰可见。屏幕底部刚好露出下一排。

按一次 <kbd>↓</kbd>，轮播停下来。左右翻看，停在感兴趣的那部上，就能看静音预览。再按一次 <kbd>↓</kbd>，整排片单滑上来。

## 四下方向键，挑到一部剧

从首页顶部出发，按 <kbd>→</kbd> <kbd>↓</kbd> <kbd>↓</kbd> <kbd>→</kbd>。白色胶囊移到哪个标签，页面就跟到哪里。一路都不用按确认。

| <kbd>→</kbd> 切到「剧集」 | <kbd>↓</kbd> 进入第一排「全部」 |
| :---: | :---: |
| ![顶部白色胶囊移到剧集，页面随即切换](docs/screenshots/series.jpg) | ![第一张海报横向展开，底下露出热播韩剧](docs/screenshots/first-row.jpg) |
| **<kbd>↓</kbd> 往下逛到「热播韩剧」** | **<kbd>→</kbd> 从《爱的迫降》移到《与恶魔有约》** |
| ![向下进入热播韩剧，选中第一部爱的迫降](docs/screenshots/category.jpg) | ![向右移动后第二张海报展开，上一排保持原位](docs/screenshots/focus.jpg) |

**一排就是一个分类。** 想从「全部」换到「热播韩剧」，往下走一排就到了，不用回顶部找菜单。

**选中的海报会横向展开。** 左右挑片时，只有这一排在动。相邻的海报稍稍让位，上一排和下一排都留在原处。

## 第一排放什么，首页就轮播什么

![首页片单，「正在热播」和「热播韩剧」上下排列](docs/screenshots/rows.jpg)

最近在追韩剧？把「热播韩剧」移到首页第一排，**顶部轮播也跟着变**，依次展示这一排的前六部。想重温港片，就把「经典港片」排在电影页最前面。

有哪些分类，由你的订阅决定。首页、剧集和电影各自记住排列顺序。不看的栏目可以隐藏，选「跟随订阅」就能恢复原来的排列。

| 设置 → 片单管理 | 搜索 → 拼音选字 |
| :---: | :---: |
| ![按页调整片单顺序和显隐](docs/screenshots/shelves.jpg) | ![输入 SHAN，键盘上方出现汉字候选，右侧直接显示海报](docs/screenshots/pinyin.jpg) |

## 片名还没输完，海报先出来了

想找《善意的竞争》，输首字母 **SY**，右边就会列出片库里匹配的海报。认出封面，直接移过去选。想打「善」字，输 **SHAN**，在键盘上方选字。

支持中文、全拼、首字母和英文。输入时先匹配本地片名，按「搜索」后再查订阅站点。

## 开始使用

1. **安装**　支持 Android TV 8.0 及以上和 Google TV。64 位 ARM 系统选 [ARM64](https://github.com/tonyma-byte/robox-tv/releases/latest/download/robox-tv-arm64-v8a.apk)，32 位 ARM 系统选 [ARM32](https://github.com/tonyma-byte/robox-tv/releases/latest/download/robox-tv-armeabi-v7a.apk)。
2. **手机粘贴，电视接收**　手机和电视连到同一可信局域网。在电视上选「扫码配置」，用手机扫码、粘贴订阅地址并发送。也可以直接在电视上输入。
3. **下次打开，接着看**　有效订阅会自动保存。点播和直播可以分开添加，临时断网也会保留原地址。更换订阅请到「设置 → 订阅地址」。

**请自备有权使用的订阅。** [首次打开的界面](docs/screenshots/setup.png)只有手动输入和扫码配置。截图展示的是外部测试片单，安装包不含片库、订阅地址、直播频道或第三方解析插件。

<details>
<summary><strong>看片时，遥控器还能做什么？</strong></summary>

- **点播**　短按右键快进 10 秒。长按逐步进入 2×、4×、8×，松开恢复正常速度。支持收藏、续播和自动播放下一集。
- **直播**　左右换台，上下切换当前频道的可用线路。线路出错时，先试同一频道的其他线路。
- **安静浏览**　「静音预览」和「界面音效」可以在设置里分别关闭。

</details>

<details>
<summary><strong>支持哪些订阅？播放失败时怎么办？</strong></summary>

支持通过 HTTP(S) 添加 CMS JSON、兼容 TVBox 配置中的 HTTP 站点（类型 1、4）、`lives`、M3U 和分组 TXT。多个兼容站点可以聚合浏览，也可以单独选站。仅含 CSP、依赖外部解析器或要求网盘授权插件的站点无法直接使用。

全屏播放优先使用 SurfaceView。解码失败时尝试备用解码器，有可用低清晰度轨道时再降档。仍无法播放时，会在当前订阅里寻找同一部、同一集的其他线路，尽量接着原进度播。实际效果取决于设备和订阅提供的资源。

</details>

<details>
<summary><strong>海报、缓存与隐私</strong></summary>

先加载屏幕内的海报，再预取左右相邻的图片。选中时优先展示横图，只有竖图时保留原比例，用柔化的背景填满两侧。缓存上限随设备内存和可用存储空间调整。

订阅、收藏、进度和片单偏好保存在应用本地。扫码配置使用局域网临时 HTTP 页面，传输未加密。成功、退出、转入后台或满 5 分钟后页面关闭。

默认使用订阅提供的图片。手动开启「高级设置 → 高清海报 · TVmaze」后，部分剧集会用剧名向 [TVmaze](https://www.tvmaze.com/api) 查询剧照，不携带订阅地址和请求头。元数据按 [CC BY-SA](https://creativecommons.org/licenses/by-sa/4.0/) 使用，作品图片归各自权利人所有。

</details>

## 设计参考与开源许可

robox TV 基于 [修狗 TV v1.5.1](https://github.com/qfw66/xiugou-tv/tree/v1.5.1) 改造，沿用桌面项目的图标、数据模型、片名匹配和部分网络工具。顶部胶囊导航和首页轮播参考 Netflix 电视端。片单按行浏览、选中海报展开、拼音选字和长按倍速都为遥控器操作做了适配。本项目与 Netflix 无关联。

界面使用 Flutter，播放使用 [AndroidX Media3](https://github.com/androidx/media)，扫码配置使用 [ZXing](https://github.com/zxing/zxing)，中文候选字表来自[雾凇拼音](https://github.com/iDvel/rime-ice)。

[从源码构建](docs/BUILD.md) · [更新记录](CHANGELOG.md) · [GPL-3.0](LICENSE) · [第三方说明](licenses/ATTRIBUTION.txt)
