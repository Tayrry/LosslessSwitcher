# 无损切换器

无损切换器是一款 macOS 菜单栏应用，可读取 Apple Music 当前曲目的采样率，并自动调整默认音频输出设备。

## 功能

- 根据 Apple Music 当前曲目自动匹配输出采样率
- 支持手动选择设备可用采样率
- 显示当前曲目、专辑封面、输出设备和传输格式
- 提供播放、暂停、上一首和下一首控制
- 根据专辑封面生成界面主题色
- 菜单栏可显示应用图标或当前采样率

## Beta 版本要求

- macOS 14 或更高版本
- Apple Silicon Mac（当前 Beta 为 `arm64`）
- Apple Music
- 支持切换采样率的 Core Audio 输出设备

## 安装

1. 从 [Releases](../../releases) 下载最新 Beta DMG。
2. 打开 DMG，将 `LosslessSwitcher.app` 拖入“应用程序”。
3. 首次启动时允许应用访问 Apple Music。

当前 Beta 尚未经过 Apple 公证。如果 macOS 阻止首次启动，请在 Finder 中右键应用并选择“打开”。仍无法打开时，可执行：

```bash
xattr -dr com.apple.quarantine /Applications/LosslessSwitcher.app
```

## 已知限制

- Apple Music 提供的位深信息有限，传输格式以当前输出设备为准。
- 部分 DAC 或虚拟音频设备不允许应用修改采样率。
- 当前 Beta 未使用 Developer ID Application 证书签名，也未经过 Apple 公证。

## 本地构建

```bash
swift build
./script/build_and_run.sh
```

生成 Beta DMG：

```bash
RELEASE_TAG=v0.1.0-beta.1 ./script/package_release.sh
```

输出文件位于 `outputs/`。
