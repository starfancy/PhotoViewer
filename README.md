# PhotoViewer

一个用 Swift + AppKit 手写的 macOS 本地看图应用：只读、离线、启动快。在 Finder 里双击一张图，就能用方向键在同一文件夹内前后翻页，看基础文件信息与 EXIF，也能直接放幻灯片。

为什么要做这个？因为MacOS的预览连前后翻页都不提供，但我不想把我的十万张照片都放进相册。

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-orange?logo=swift)
![AppKit](https://img.shields.io/badge/AppKit-native-blue)
![no dependencies](https://img.shields.io/badge/dependencies-none-brightgreen)

![应用窗口](docs/screenshots/app-window.jpg)

*打开一张 4790×3186 的 JPEG：33% 适应窗口，右侧信息面板显示文件信息与 EXIF（Panasonic DC-G9 / 14-45mm / f6.3 / 1/250s / ISO 200）。*

## 特性

**打开与浏览**

- Finder 双击、右键「打开方式」、拖拽到窗口、`open -a` 或命令行参数打开
- 同一文件夹内前后翻页，列表按文件名自然排序；切文件夹时队列与缩略图整体换新，不会串图
- 当前文件被外部删除/移动时自动跳过并跳到相邻图，不会停在空白窗口
- 显示层旋转（`⌘L`/`⌘R`）、平移、缩略条跳转、沉浸式全屏

**缩放与动效**

- 10%–1600%，双击在「适应窗口」与 100% 间切换
- 按钮/快捷键缩放走 220ms 的逐帧动画（`CADisplayLink` 插值，锚点下的内容不漂移）
- 滚轮与捏合是「蓄力」式：滚动时只累计目标比例，停手 0.18 秒后再一次性动画到位，连续滚动不会互相打断

**大图性能**

- 两阶段加载：先出 2048 长边的预览，再替换全分辨率；解码与显示并行
- 分级位图：全图 / 2048 / 1024 三档，按显示所需像素选最小够用的一档
- 预取前后各 3 张，按「当前 > 下一张 > 上一张 > 更远」优先级排队，翻页代际切换时取消上一代任务
- 内存缓存按成本做 LRU（预算 512MB，系统内存告警时收缩到 64MB）；缩略图另有磁盘缓存（200MB LRU）
- 缩略条隐藏时不请求任何缩略图

**信息与只读**

- 文件段：名称、尺寸、像素、格式、大小、修改时间
- EXIF 段：相机、镜头、光圈、快门、ISO、焦距、曝光补偿、白平衡、闪光灯、GPS
- 全程只读：旋转、缩放、幻灯片都不会写回文件，不提供导出/另存

**幻灯片**

- `⌘⇧P` 开始，间隔 3 / 5 / 10 秒可选；空格暂停/继续，`Esc` 逐层退出
- 末张自动结束（默认不循环）

## 系统要求

- macOS 14 (Sonoma) 及以上
- Swift 6 工具链（Command Line Tools 即可，不需要完整 Xcode）

## 快速开始

```bash
git clone <repo-url> PhotoViewer
cd PhotoViewer

./scripts/build-app.sh release      # 产物: build/PhotoViewer.app
./scripts/build-app.sh debug        # 调试版，写 /tmp/photoviewer-debug.log
```

运行：

```bash
open -a "$PWD/build/PhotoViewer.app" /path/to/photo.jpg
open -a "$PWD/build/PhotoViewer.app" /path/to/folder      # 从文件夹首张开始
```

构建脚本做三件事：`swift build` 编译、组装 `.app`（`Contents/MacOS` + `Resources`）、ad-hoc 签名后注册到 LaunchServices，所以 Finder 右键里能立即看到。没有开发者账号也能跑。

双击图片用哪个程序打开由 LaunchServices 按文件类型（UTI）决定，系统不允许应用自行抢占，需要手动设置一次：

- **图形方式**：Finder 里选一张图片 → `⌘I` 显示简介 →「打开方式」选 PhotoViewer →「更改全部」。每种格式（jpg / png / heic …）各做一次，只改当前格式
- **命令行**：`swift scripts/set-default-app.swift`，一次覆盖 JPEG / PNG / HEIC / HEIF / TIFF / GIF / BMP / WebP，底层同样写 LaunchServices 关联

如果「打开方式」里看不到 PhotoViewer，先执行一次 `./scripts/build-app.sh release`（脚本会把它注册到 LaunchServices），再重开简介窗口。

## 快捷键

| 快捷键 | 功能 |
| --- | --- |
| `←` / `→`（`↑` / `↓`） | 上一张 / 下一张 |
| 双击画面 | 适应窗口 ↔ 100% |
| 滚轮 / 捏合 | 缩放（锚点跟随鼠标，停手后动画到位） |
| `⌘0` / `⌘1` | 适应窗口 / 100% |
| `⌘+` / `⌘-` | 放大 / 缩小 |
| `⌘L` / `⌘R` | 左转 / 右转 90°（仅显示，不写文件） |
| `⌘⇧0` | 复位旋转 |
| `⌘O` | 打开文件或文件夹 |
| `⌘⇧O` | 选择文件夹浏览 |
| `空格` | 显示 / 隐藏底部缩略条；幻灯片中暂停 / 继续 |
| `⌘⇧P` | 开始幻灯片 |
| `Esc` | 退出幻灯片 → 退出全屏 → 关闭窗口 |
| `⌘I` | 显示 / 隐藏右侧信息面板（文件信息 + EXIF） |
| `⌃⌘F` | 全屏 |
| 拖拽图片到窗口 | 打开该图片及其所在目录 |

## 实现要点

**自绘的图像视图，不用 `NSScrollView`**

缩放与平移由一个 `PhotoImageView` 内部统一管理：`scale` 表示「每个图像像素占几个 point」，`panOffset` 是视图中心到图像中心的偏移。100% 定义为 `1/backingScaleFactor`，这样 Retina 上一个图像像素对应一个物理像素；旋转只改绘制时的 CTM，不动位图。

**解码走 ImageIO，一次源两种产出**

`CGImageSource` 同时产出预览与全图，非 `.up` 方向用 `CIImage.oriented()` 矫正。缩略图单独走快速解码，并写入磁盘缓存（键为 `SHA256(路径|mtime|大小|尺寸)` 前 32 位，命中时刷新 mtime 参与 LRU）。

**并发与取消**

`DecodeLimiter` 是带优先级的信号量（当前图 0、下一张 1、上一张 2、更远 3+），全局 4 并发；`ImagePipeline` 用 `pending` 表按 cacheKey 去重，相同图片不会被解两遍。翻页时 `Prefetcher` 的 generation 自增，上一代未开始的任务直接作废。

**动效**

自绘属性不是 Core Animation 的可动画属性，所以缩放动画用 `NSView.displayLink(target:selector:)`（macOS 14 的 `CADisplayLink`）在主 runloop `.common` 模式下逐帧驱动：几何插值 `scale = start × (target/start)^eased`，平移线性插值并每帧夹到边界。动画期间把插值质量降一档，结束后恢复。

## 目录结构

```
Sources/PhotoViewer/
  App/       入口、AppDelegate、菜单
  Model/     PhotoItem、FolderBrowser（扫描、类型过滤、排序）
  Image/     ImageDecoder、ImageCache、ImagePipeline、Prefetcher、DecodeLimiter、ThumbnailDiskCache
  UI/        PhotoImageView（自绘缩放/拖拽/动效）、ViewerToolbar、ViewerWindowController、
             InfoPanelView、ThumbnailStripView
  Metadata/  ExifReader
  Support/   AppConfig、DebugLog、Perf
Resources/   Info.plist（文件类型关联）、AppIcon.icns
scripts/     build-app.sh（编译 + 打包 + 签名 + 注册）
docs/        技术方案、截图
```

## 调试

构建 debug 版后，用环境变量可以无头验证行为（都不写 `UserDefaults`）：

| 变量 | 作用 |
| --- | --- |
| `PV_SNAPSHOT` / `PV_SNAPSHOT_DELAY` | 延迟若干秒把窗口离屏渲染成 PNG 后退出（不需要屏幕录制权限） |
| `PV_SHOW_INFO` / `PV_SHOW_STRIP` | 本次运行展开信息面板 / 缩略条 |
| `PV_PERF=1` | 性能打点写入 `/tmp/photoviewer-perf.log`，同时走 `os_signpost` |
| `PV_AUTO_NEXT=N` | 启动后自动前进 N 次，量化翻页耗时 |
| `PV_PRESSURE_AFTER=N` | 启动 N 秒后模拟系统内存告警，验证缓存收缩 |
| `PV_AUTO_SWITCH=/path` | 启动后切到另一张图，验证换目录清理 |
| `PV_ZOOM_ANIM=百分比` | 启动 1.5 秒后触发一次带动画的缩放，日志逐帧记录 |
| `PV_WHEEL_ZOOM=1` | 模拟 5 次连续滚轮，验证蓄力累积与停手后到位 |
| `PV_SLIDESHOW=间隔` | 以指定间隔自动开始幻灯片（不进全屏） |

```bash
PV_PERF=1 PV_AUTO_NEXT=9 .build/debug/PhotoViewer /path/to/photo.jpg
PV_SLIDESHOW=1.5 .build/debug/PhotoViewer /path/to/folder/first.jpg
```

## 已知限制

- 截断的 JPEG 会被 ImageIO 容错解码成完整尺寸的残缺图（`CGImageSourceGetStatus` 仍报 complete），只能靠肉眼判断
- RAW 全图解码失败时退回内嵌预览，尚未在真实 RAW 上验证
- 设置项目前只有「信息面板 / 缩略条显示状态」与窗口位置记忆，其余为固定值
- 文件关联需要用户手动设置默认应用

## 文档

- [需求规格说明书](PhotoViewer-需求规格说明.md)：功能需求、性能指标、验收场景与里程碑
- [技术方案](docs/技术方案.md)：架构取舍、实现状态、各阶段实测数据与问题修复记录
