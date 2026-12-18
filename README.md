# 光谱暗房 · Spectral Darkroom for iPhone

<img src="ios/SpectralDarkroom/Icon/AppIcon-1024.png" width="96" align="right" alt="光谱暗房应用图标">

把一张照片放进不同的胶片和相纸组合里，直接对比冲印效果。喜欢的颜色可以存成配方，再用到一组照片上。

**当前源码 0.10.0 · 构建 16**　适用于 iOS 18 及以上的 arm64 iPhone。基于 SpektraLab 的非官方实验性移植，采用 SwiftUI 和 C++/Metal，在设备上处理照片。

[已发布的 0.7.0 IPA（约 12 MB）](https://github.com/IsBEICHEN/SpectralDarkroom-iOS/releases/download/v0.7.0/SpectralDarkroom-0.7.0-unsigned.ipa) · [发布说明](https://github.com/IsBEICHEN/SpectralDarkroom-iOS/releases/tag/v0.7.0) · [更新记录](CHANGELOG.md) · [后续计划](docs/ROADMAP.md) · [开发文档](ios/README.md)

> **安装前需要重新签名。** 下载包仅带本地 ad-hoc 签名，无法直接安装到 iPhone。请使用自己的 Apple 开发团队和匹配的描述文件重新签名。已完成 macOS 和 iOS 模拟器回归测试，真机安装、长时间渲染和内存占用仍待验证。

## 0.10.0 · 边框与水印

从「导出照片」或「批量冲印」打开「边框与水印」。首次启动时两项都关闭。只想保留调色结果，直接保存即可。

![胶片齿孔、复古相纸与水印设置的模拟器预览](docs/screenshots/11-frames-watermarks.jpg)

1. **选边框**　「留白」适合简洁的相册排版，「复古相纸」会在底部多留一段写字的位置，「胶片齿孔」会在两侧排布齿孔。可以更改纸色、留白和画布比例。
2. **加水印**　输入署名或标题，或单独点选「相机型号」「曝光参数」「拍摄日期」。可调整位置、字号、不透明度和安全边距。选「底边」时文字印在相纸下方，无边框时可直接印在照片上。
3. **检查成片**　点「完成」返回导出页，核对预览和最终像素尺寸。边框计入所选长边，照片会按比例完整放进画布。点复位图标再点「完成」可同时清除边框与水印。
4. **批量应用**　选片后会按批量设置预览第一张。整批共用版式与自定义文字，逐张读取各自的相机型号、焦距、光圈、快门、ISO 和拍摄日期。缺失的字段会跳过。

**信息与隐私**　所选信息会直接印在成片上，分享前请检查预览。水印不会读取定位或序列号。截图中的拍摄参数为测试数据。单张和批量共用本次运行的导出设置，关闭应用后重新启动会恢复默认值。配方和草稿不保存水印文字。

## 0.9.0 · 局部调色

导入照片后，点「裁剪」左侧的「局部」。每张照片可以同时使用一个线性渐变、一个径向渐变和一个画笔蒙版。画笔蒙版可包含多笔。

![线性渐变、径向渐变与画笔的选区及调色面板](docs/screenshots/10-local-masks.jpg)

| 想调整的区域 | 操作 |
| --- | --- |
| 天空或地面 | 选「线性渐变」，从效果最强处拖向最弱处。拖动中点平移渐变，拖动两端改变方向与范围。 |
| 人脸或主体 | 选「径向渐变」，从中心向外拖。金色点移动圆心，黑色点调整半径。点「反选」可改为调整周围区域。 |
| 不规则细节 | 选「画笔」，单指绘制或擦除，滑动调节画笔半径。双指可缩放或移动照片，双指轻点两次恢复全图。 |

每个蒙版可分别调整曝光、色温、饱和度和羽化。新蒙版默认提亮 0.50 EV。点「隐藏选区」检查实际效果，点电源图标可暂停当前蒙版。红色选区和控制点不会出现在导出的照片里。

蒙版支持撤销、重做，随当前照片的草稿保存。重新裁剪或旋转后，选区仍跟随原来的景物。套用配方会保留当前照片的蒙版，换照片、保存或分享配方、批量冲印均不会带入这些选区。

## 0.8.0 · 试用 LUT 与配方分享

![0.8.0 的 LUT 预览、配方分享和导入确认](docs/screenshots/09-lut-recipes.jpg)

1. 将 [Amber Dusk 调色表](examples/Amber-Dusk.cube) 和 [Amber 配方](examples/Amber.json) 保存到 iPhone 的「文件」。
2. 导入一张照片，在「微调 → 调色与效果 → LUT」点「导入 .cube」。拖动滑块调整强度，关闭开关可暂时停用效果。点「移除」只取消当前照片的关联，垃圾桶会删除应用内的调色表。
3. 打开「配方 → 从文件导入配方」，选择 `Amber.json`，确认名称后点「导入」。再点列表中的 Amber，使用配方保存的 59% 强度。同名配方会自动加上序号。
4. 点已存配方右侧的「… → 分享配方」，通过系统分享面板导出 JSON。文件包含配方名称、材料、调色参数、LUT 名称和内容标识，不包含照片、裁剪、局部蒙版、草稿、文件路径或 LUT 数据。

**交换配方**　如果另一台设备缺少对应的 LUT，可先套用其他参数，随后导入同一份调色表。即使文件已改名，应用仍能按内容识别并恢复强度。分享第三方 LUT 前请确认允许分发。

**格式范围**　支持 2–65 阶、最大 16 MB 的 UTF-8 三维 `.cube` 文件。输入按 Display P3 编码值处理，曲线之后进行三线性插值。为相机 Log 素材制作的 LUT 可能产生不同效果。

## 第一次冲印

1. **选照片**　从系统照片选择器导入 JPEG、HEIC 或系统可解码的 RAW。导入时长边上限为 4096 像素。应用保留相册原片。
2. **选胶片和相纸**　25 种胶片、9 种相纸可供选择。卡片会用当前照片生成预览。负片会匹配推荐相纸，不兼容的相纸显示为灰色。反转片直接扫描。
3. **对比与微调**　长按查看原图，双指最多放大 5 倍。调整曝光、颗粒、光晕、白平衡和五点曲线，支持最多 60 步撤销与重做。点「裁剪」可调整比例和旋转方向。
4. **保存与复用**　将设置存为配方，或导出 Display P3 JPEG（质量 70%–100%）和每通道 16 位的 PNG。可选最大可用尺寸或将长边限制为 2560、1600 像素。导出记录支持回看、分享和删除本机副本。

## 其他编辑工具

| 功能 | 在哪里使用 |
| --- | --- |
| 实时直方图 | 点预览右下角的图标展开，点图表切换 RGB 与亮度。统计范围跟随裁剪框。 |
| 八色 HSL 分色 | 在「微调 → 调色与效果 → HSL 分色」中选颜色，分别调整色相、饱和度和明度。 |
| 暗角与锐化 | 在「效果」中调整暗角、中点、锐化强度和半径。这些设置可随配方批量应用。 |
| 自动草稿 | 默认在本机保存最近一张导入照片的副本、调色、构图和局部蒙版。重启后自动恢复，点草稿状态可选择「关闭并删除草稿」。 |

**批量冲印** 每批最多 30 张。请保持应用在前台。停止后可在同一窗口继续，已保存的照片会跳过。关闭窗口会结束本批任务。批量冲印不会替换单张草稿。

**本机存储** 新照片成功存为草稿后才会替换旧草稿。草稿不参与系统备份，也不保留撤销历史和批量队列。导出记录另存一份文件，删除应用内记录不会删除相册照片。

<details>
<summary>查看更多画面和照片来源</summary>

以下画面来自 iPhone 模拟器。新版本所用示例照片见[参考图片授权说明](ios/Tools/reference-images/NOTICE.md)。

![0.7.0 的直方图、HSL 分色、暗角与锐化、草稿恢复](docs/screenshots/08-hsl-effects-draft.jpg)

![0.6.0 的曲线、白平衡、取景框和导出尺寸](docs/screenshots/07-color-crop-export.jpg)

下图展示 0.5.0 的胶片预览、配方库和批量冲印结果。

![0.5.0 的胶片收藏、配方库和批量冲印](docs/screenshots/06-recipes-batch.jpg)

### 早期版本截图

以下画面展示早期版本从导入到导出的操作流程。

| ① 导入照片 | ② 胶片预览 |
|:---:|:---:|
| <img src="docs/screenshots/01-import.png" width="260" alt="导入照片的应用首屏"> | <img src="docs/screenshots/02-film.png" width="260" alt="Earthrise 照片的胶片冲印预览"> |
| **③ 选择相纸**<br><img src="docs/screenshots/03-paper.png" width="260" alt="选择相纸"> | **④ 调整参数**<br><img src="docs/screenshots/04-adjust.png" width="260" alt="调整曝光与颗粒"> |

<p align="center">
  <strong>⑤ 导出记录</strong><br>
  <img src="docs/screenshots/05-history.png" width="260" alt="导出记录">
</p>

早期版本的演示照片是 NASA 阿波罗 8 号拍摄的 [Earthrise](https://science.nasa.gov/resource/image-earthrise/)（AS08-14-2383）。[苹果 App Store 的官方编辑文章](https://apps.apple.com/id/iphone/story/id1480183734)也曾介绍这张照片。照片来自 NASA，截图不代表 Apple 或 NASA 对本项目的认可。NASA 的[媒体使用说明](https://www.nasa.gov/nasa-brand-center/images-and-media/)适用于该照片。本仓库只包含应用截图，不分发苹果 Landmarks 示例包的照片。

</details>

## 下载与校验

构建 0.10.0 请使用下方源码构建命令。仓库 `downloads/` 中保留上一次发布的 0.7.0 安装包及其校验值。

[仓库内的 0.7.0 副本](https://raw.githubusercontent.com/IsBEICHEN/SpectralDarkroom-iOS/v0.7.0/downloads/SpectralDarkroom-unsigned.ipa) 与 Release 附件内容相同。下载 Release 附件后，可在文件所在目录运行以下命令。

```sh
shasum -a 256 SpectralDarkroom-0.7.0-unsigned.ipa
```

0.7.0 的 SHA-256 为 `b2bef403a538f4068f37b5305cc512629721c2608a014513b84fa2907d7d323f`。

<details>
<summary>旧版 0.2.6</summary>

[下载 0.2.6 IPA](https://raw.githubusercontent.com/IsBEICHEN/SpectralDarkroom-iOS/39b1d0ef146617d940794f9cd9c2402955160a78/downloads/SpectralDarkroom-unsigned.ipa) · [对应源码](https://github.com/IsBEICHEN/SpectralDarkroom-iOS/tree/39b1d0ef146617d940794f9cd9c2402955160a78)

SHA-256 为 `aa6bd69e64c0942bfd8bef2b6d39873579eab1ad34ba1575fad8df85c9572786`。旧版同样需要重新签名。

</details>

## 从源码构建

在装有 Xcode、iOS SDK 和 Python 3 的 Apple 芯片 Mac 上，从仓库根目录运行以下命令。

```sh
./ios/build-iphone.sh
./ios/Tools/verify-ipa.sh ios/out/SpectralDarkroom-unsigned.ipa
./ios/Tools/test-engine.sh
```

构建脚本生成 `ios/out/SpectralDarkroom-unsigned.ipa`。启动一个 arm64 iPhone 模拟器后，运行 `./ios/Tools/test-engine.sh --simulator booted` 可在模拟器复测。详见[构建、图像处理与测试](ios/README.md)。

## 来源与许可

- 本项目从 Hanze Qiu 的 [SpektraLab](https://github.com/JamesQiu2005/SpektraLab) 移植 C++/Metal 引擎与部分资源，重新实现了 iPhone 界面。应用和引擎采用 [GPL-3.0-or-later](LICENSE.txt)。
- 胶片过程模型、胶片和相纸配置及印相 LUT 源于 Andrea Volpato 的 [spektrafilm](https://github.com/andreavolpato/spektrafilm)。配置和 LUT 采用 [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/)，详见[材料来源说明](engine/resources_product/NOTICE.md)。
- Apple 的 `metal-cpp` 头文件采用 [Apache-2.0](engine/third_party/metal-cpp/LICENSE.txt)。[参考照片及作者](ios/Tools/reference-images/NOTICE.md)另列。
- 本项目与上述项目没有官方关联。SpektraLab 的名称与图标不包含在上述许可中。光谱暗房使用[独立绘制的图标](ios/Tools/make-app-icon.swift)，详见[应用声明](ios/SpectralDarkroom/NOTICE.md)。
