# 从源码构建

构建脚本在 macOS ARM64 上验证。项目使用 Flutter AOT 和 Android 原生宿主，脚本按架构提取 Flutter SDK 自带引擎。构建不需要已有 APK 或第三方站点文件。

## 工具

- Flutter 3.47.3、JDK 17、Gradle 8.10.2
- Android SDK Platform 35、Build Tools 35.0.0、Android NDK r27c 中的 `llvm-strip`
- Bash、rsync、zip、unzip。将 `gradle` 和 `llvm-strip` 放入 PATH，设置 `FLUTTER_ROOT`、`ANDROID_HOME` 和 `JAVA_HOME`。

## 构建与验证

在仓库根目录执行。首次构建需下载 SDK 组件及依赖。

```sh
export PATH="$JAVA_HOME/bin:$FLUTTER_ROOT/bin:$PATH"
flutter precache --android
flutter pub get
dart analyze lib test
flutter test --no-pub
./build.sh arm64-v8a
./build.sh armeabi-v7a
```

输出在 `build/apk/`。未指定签名时使用本地 Android 调试证书，不能直接覆盖安装发行版。自行发布时，在本地设置 `ROBOX_KEYSTORE` 为签名文件的绝对路径，别名为 `robox`，`ROBOX_STORE_PASSWORD` 为密钥库与密钥共用的密码。不要提交签名文件或密码。

默认从 Google 和 Maven Central 获取依赖。可设置 `CENTRAL_MIRROR=1` 使用 Google 提供的 Maven Central 镜像。依赖已缓存时可设 `OFFLINE=1`。

## 测试

```sh
mkdir -p build/poster-tests
javac -d build/poster-tests android/app/src/main/java/tv/robox/app/PosterStore.java test/tv/robox/app/PosterStoreTest.java
java -cp build/poster-tests tv.robox.app.PosterStoreTest build/poster-tests
```

Flutter 测试中使用模拟通道验证站点筛选、订阅持久化、扫码页面、焦点切换和播放恢复。测试夹具不会打进 APK。发布版只加载支持的 HTTP 站点，不带 CSP 运行时。

安装后可通过 Android TV 启动器打开，也可执行以下命令。

```sh
adb install -r build/apk/robox-tv-arm64-v8a.apk
adb shell am start -W -n tv.robox.app/.TvActivity
```

首次启动应只出现「输入订阅地址」与「扫码配置」。下载发行包时，使用发布页同版本的 `SHA256SUMS.txt` 核验文件。
