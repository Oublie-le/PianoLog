# PianoLog

在 Mac 上录制钢琴 MIDI，编辑音符，导出标准 MIDI 和可以直接播放的钢琴 WAV。支持外接 MIDI 键盘、电脑键盘和屏幕琴键。录音和音频处理都在本机完成，无需麦克风或账户。

[下载 PianoLog 1.4.0 · 1.85 MB](https://github.com/Oublie-le/PianoLog/releases/download/v1.4.0/PianoLog-1.4.0-macOS-arm64.zip) · [查看所有版本](https://github.com/Oublie-le/PianoLog/releases)

![PianoLog 主窗口，包含录音库、钢琴卷帘、踏板与键盘](Docs/PianoLog.png)

## 按需安装音色

适用于 **Apple 芯片 Mac，macOS 14 及以上**。解压 ZIP，把 PianoLog.app 放进「应用程序」并打开。自带系统三角钢琴，首次启动无需下载音色。

1. 点左侧钢琴图下的「下载音色包」，在菜单中挑选一架琴，浏览器会下载对应文件。也可直接点下表中的琴名。
2. 双击下载的 `.pianopack`，或在 PianoLog 中点「文件 → 导入音色包…」。支持一次选择多个文件。
3. 导入后会自动切换到最后一款成功安装的钢琴。按空格回放，用琴名两侧的箭头比较音色，选好后即可导出 WAV。

| 单独下载 | 下载大小 | 安装后占用 | 采样特点 |
| --- | ---: | ---: | --- |
| [Yamaha 立式](https://github.com/Oublie-le/PianoLog/releases/download/v1.4.0/PianoLog-Yamaha-Upright.pianopack) | 42.1 MB | 320 MB | 两轮击弦和松键采样 |
| [Knight 立式](https://github.com/Oublie-le/PianoLog/releases/download/v1.4.0/PianoLog-Knight-Upright.pianopack) | 163.6 MB | 548 MB | 支持延音踏板，省略踏板机械噪声 |
| [Kawai 三角](https://github.com/Oublie-le/PianoLog/releases/download/v1.4.0/PianoLog-Kawai.pianopack) | 44.5 MB | 912 MB | 4 层力度 |
| [Yamaha C3](https://github.com/Oublie-le/PianoLog/releases/download/v1.4.0/PianoLog-Yamaha-C3.pianopack) | 156.2 MB | 1.75 GB | 混合近距离与 Decca Tree 录音 |
| [Steinway B 1895](https://github.com/Oublie-le/PianoLog/releases/download/v1.4.0/PianoLog-Steinway-B.pianopack) | 195.7 MB | 1.79 GB | 独立延音踏板采样 |
| [Yamaha C5](https://github.com/Oublie-le/PianoLog/releases/download/v1.4.0/PianoLog-Yamaha-C5.pianopack) | 742.7 MB | 2.59 GB | 16 层力度，包含标准和柔和两个预设 |

一次只需安装想用的琴。安装后可离线演奏，原始下载文件可另存备份。重复导入同一包会复用已验证的音色。导入会暂停回放并保留当前位置，录音和导出期间请等操作完成后再导入。

1.4.0 识别本页六个 PianoLog 音色包，不支持直接导入 SF2、SFZ 或插件。1.3.0 不支持单包导入。希望一次下载全部音色时，可继续使用 [1.3.0 完整版](https://github.com/Oublie-le/PianoLog/releases/download/v1.3.0/PianoLog-1.3.0-macOS-arm64-full.zip)（下载约 1.31 GB，首次还原约 7.91 GB）。各版本共享录音库，独立安装的音色与旧版完整缓存分开保存。

应用使用本地临时签名，未经 Apple Developer ID 签名或公证。macOS 可能会阻止首次打开。请核对下载来源和 [SHA256SUMS.txt](https://github.com/Oublie-le/PianoLog/releases/download/v1.4.0/SHA256SUMS.txt)，参阅 [Apple 关于安全打开 App 的说明](https://support.apple.com/zh-cn/102445)。

## 录制与回放

1. 连接钢琴的 USB MIDI 接口，在「MIDI 输入」选琴。使用琴本身的扬声器时，可关闭软件监听以免重音。
2. 按 **R** 等待录制。第一个音符触发计时，按 **空格** 结束。录音自动保存在本地。
3. 按 **空格** 播放或暂停，按 **C** 循环，按 **B** 开关节拍器。安装音色后，播放时点侧栏琴名两侧的箭头即可切换音色，按住的琴键会以新音色重新起音。录制与导出时音色锁定。
4. 在钢琴卷帘选中音符，编辑音高或力度，保存为副本。按 **⌘O** 导入 MIDI，按 **⌘E** 同时导出 MIDI 和 WAV。
5. 没有外接琴时，选择「电脑键盘」。白键用 A S D F G H J K，黑键用 W E T Y U，按住 Shift 延音，用 Z 或 X 切换八度。

MIDI 保存演奏事件，包括按键、力度、通道和踏板。WAV 由所选钢琴音色离线渲染，格式为 48 kHz、24 位立体声 PCM，保留 1.5 秒尾音。节拍器和监听音量不写入导出文件。要录制电钢琴自身的声音需要单独采集音频。

导入支持按拍计时的格式 0 与 1。导出为单轨格式 0，保留原事件的实际时间，使用单一参考速度。原分轨、变速图和 SysEx 不能完整往返，请保留原 MIDI。

- 录音库位于 `~/Library/Application Support/PianoLog/Takes/`。可从录音库的文件夹图标打开，请单独备份。
- 独立导入的音色位于 `~/Library/Application Support/PianoLog/Banks-1/`。升级应用后仍可使用。
- 完整版音色缓存位于 `~/Library/Caches/studio.pianolog.recorder/Banks-1.3/`。缓存缺失时，下次启动会从应用包中重新生成。

## 从源码构建

需要 macOS 14 或更新版本、带有 Swift 编译器和 macOS SDK 的 Xcode Command Line Tools。以下命令从仓库根目录运行，使用当前 Mac 的处理器架构。构建脚本只写入新的目标目录。

### 轻量版（支持独立音色包）

```zsh
./build.command "$PWD/build/lite/PianoLog.app" system
open "$PWD/build/lite/PianoLog.app"
```

### 完整版

Git 仓库只保存源代码、界面资源与采样清单。以下第一条命令用 Python 3 和 curl 下载三个上游乐器包，按清单提取并验证 1,759 个 FLAC 文件。已有音色目录时也可用 [本地整理脚本](Tools/PreparePianos.py) 准备 Pianos 目录。发布的完整版已携带所需文件，使用者无需执行这些步骤。

```zsh
python3 Tools/fetch_pianos.py Pianos
./build.command "$PWD/build/full/PianoLog.app" full
open "$PWD/build/full/PianoLog.app"
```

[索引文件](Resources/Banks.json) 保存每个采样文件的 SHA-256、播放分区以及解码后整库的校验值。首次启动在后台把无损音频还原为立体声浮点 PCM，逐库校验后交给本机采样器。Tools/PackPiano.swift 和 Tools/PackMore.swift 保留了原始映射转换逻辑。

### 生成独立音色包

准备好上文的 Pianos 目录后，使用空目录接收生成的包。打包脚本只读取清单列出的 FLAC，每个包都包含来源和许可说明。默认会逐包比对 [Packs.json](Resources/Packs.json) 中的文件大小和 SHA-256。应用导入时还会校验每个采样和解码后的完整音色库。

```zsh
python3 Tools/make_packs.py Pianos "$PWD/build/packs"
```

### 本地测试

测试在独立目录运行。独立音色包和完整版测试都会还原全部音色，各需约 8 GB 空间。下面的命令跳过向虚拟 CoreMIDI 设备发消息。要测试虚拟输入，请先退出会接收 MIDI 的应用，再去掉 `PIANOLOG_SKIP_VIRTUAL_MIDI=1`。

```zsh
PIANOLOG_SKIP_VIRTUAL_MIDI=1 ./test.command "$PWD/build/tests" system
PIANOLOG_PACKS="$PWD/build/packs" \
  PIANOLOG_SKIP_VIRTUAL_MIDI=1 ./test.command "$PWD/build/tests" packs
PIANOLOG_RESOURCES="$PWD/build/full/PianoLog.app/Contents/Resources" \
  PIANOLOG_SKIP_VIRTUAL_MIDI=1 ./test.command "$PWD/build/tests" full
```

## 乐器采样来源

| 音色 | 来源与许可 |
| --- | --- |
| Yamaha C5、C5 柔和 | Alexander Holm · [Salamander Grand Piano v3](https://github.com/sfzinstruments/SalamanderGrandPiano) · [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/) |
| Steinway B 1895、Kawai 三角、Knight 立式、Yamaha 立式 | Versilian Studios · [VCSL Keys](https://versilian-studios.com/vcsl-keys/) · [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) |
| Yamaha C3 | Bengt Nilsson · [Headroom Piano](https://github.com/sfzinstruments/BengtNilsson.HeadroomPiano) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |

改编包括分区映射、力度、声道平衡和混响。请保留 [C5 署名](Resources/Salamander-Credits.txt) 和 [其余钢琴署名与改编说明](Resources/Piano-Credits.txt)。这些许可仅适用于相应的音色素材。系统三角钢琴由 macOS 提供。
