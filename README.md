# EdgeRide · 广州工程测试版

本分支 `engineering` 的 Build 18 集成广州地图、双按键和 iPhone 通知，保留模拟骑行、定位诊断和串口测试。模拟路线为广州塔至花城广场。正式版见 [main](https://github.com/cells114514/EdgeRide/tree/main)。

请先阅读 [广州双版本构建、导入和实机检查](Guangzhou/README.md)。以下保留原工程版说明，原分区、构建环境和珠海地点不适用于广州版本。

---

基于 ESP32-S3 和 iPhone 的自行车码表。iPhone 提供定位并在本机规划骑行路线，码表通过蓝牙接收位置和路线，在 2.8 英寸屏幕上显示速度、里程、路名和转向提示。当前随项目提供珠海离线地图。

## 项目来源

码表固件从 Maciej Reszelski 的 [cervellopl/EdgeESP](https://github.com/cervellopl/EdgeESP) 移植而来，基线为 [cf422ca](https://github.com/cervellopl/EdgeESP/tree/cf422ca4525cbac5dc291b67e671e2e85595ee81)，保留上游 [MIT 许可证](LICENSE)。这是独立维护的移植版。

上游主要使用 3.6 英寸 480×320 并口屏和 u-blox 接收器。本项目适配 LCDWiki ES3N28P 无触控板，改用 SPI 屏、单键操作和 iPhone 定位，新增 SwiftUI 客户端、离线算路、分段蓝牙传输及本地道路底图。请按下表核对硬件，上游的并口屏接线不适用于本板。

## 当前测试硬件

| 部件 | 实测设备与工程配置 |
| --- | --- |
| 开发板 | LCDWiki ES3N28P 无触控版，ESP32-S3 QFN56 v0.2，240 MHz |
| 存储 | 芯片报告内置 8 MB PSRAM，使用 OPI。工程按 8 MB Flash 布局，QIO，单个应用分区 3 MiB |
| 屏幕 | ILI9341，2.8 英寸，横向 320×240，SPI 40 MHz，LovyanGFX |
| 手机 | iPhone 13 Pro，使用 Core Location 和 Core Bluetooth，App 最低支持 iOS 16 |
| 记录与缓存 | 板载 microSD 卡槽，实机验证挂载。骑行记录使用 FIT，可通过本地 Wi-Fi 导出 FIT / GPX |
| 定位与轮速 | 测试使用 iPhone 定位，默认关闭外接 GPS。支持可选 BLE CSC 轮速传感器 |
| 音频 | ES8311 已禁用，GPIO15 和 GPIO16 用作按键输入 |

| 信号 | GPIO |
| --- | --- |
| LCD CS / MOSI / SCK / MISO / DC | 10 / 11 / 12 / 13 / 46 |
| 背光 | 45，PWM |
| microSD SCK / MOSI / MISO / CS | 38 / 40 / 39 / 47 |
| 原生 USB D− / D+ | 19 / 20 |
| 下一页键 | GPIO15 经常开瞬时按钮接 GND，内部上拉 |
| 上一页键 | GPIO16 经常开瞬时按钮接 GND，内部上拉 |

两个按钮共用扩展口 GND，电源脚悬空。按键占用 SCL 和 SDA，请勿在此接口同时连接 I²C 外设。

屏幕初始化会给 GPIO 14 输出复位脉冲，并执行 ILI9341 软件复位。无需将 GPIO 14 外接到 EN。PlatformIO 使用通用的 esp32-s3-devkitc-1 板定义，实际内存模式和分区见 [platformio.ini](EdgeBoard/platformio.ini) 与 [partitions.csv](EdgeBoard/partitions.csv)。

## 工程测试功能

- **模拟导航**　在手机「地图」页选择「模拟珠海骑行」。模拟会替换码表当前屏幕路线，不写入骑行记录。结束模拟后可从 SD 卡读回最近缓存的路线。
- **定位诊断**　在手机「设备」页查看定位回调、精度、BLE 发送及码表接收情况。共享期间在应用缓存的 `gps-probe.txt` 中保留最近 600 条统计快照，不记录坐标。仓库不包含实机日志。
- **串口测试**　USB CDC 使用 115200 波特率，发送单个字符 `?` 查看命令，`i` 查看状态，`m` 切换演示模式，`g` 启动轮播。请在停止录制后测试，实际骑行前确认已退出模拟。
- **版本切换**　两个分支使用相同的示例应用标识。若希望在一台手机上同时保留两版，请为工程版设置不同的 Bundle ID。码表一次只能运行一份固件。

## 上手

1. 码表上电，打开 EdgeRide 的「设备」页，扫描并选择 EdgeESP。首次配对时输入码表显示的六位 PIN。
2. 在「骑行」页开启位置共享，允许精确定位。共享位置和开始骑行是两个独立操作。未录制时也可查看周边道路。
3. 在「导航」页选择起点和终点，或粘贴 WGS84 纬度、经度。默认使用 BRouter Trekking，也可切换到 EdgeRide 引擎。手机可离线预览，连接码表后发送路线。
4. 短按 GPIO15 到下一页，短按 GPIO16 到上一页。长按 GPIO16 循环调节亮度。GPIO15 保留原长按操作，有路线时在地图页切换跟随与全览，录制期间按住 0.7 至 2 秒暂停或继续，超过 2 秒结束。亮屏时松开按键触发操作，长按门槛为 700 毫秒。自动背光模式下空闲 5 分钟熄屏，按下任一键稳定 40 毫秒后亮屏，松开不执行其他操作，有通知时短按先关闭通知。
5. 手机可调节背光亮度、空闲自动调暗、主动定位请求和偏航重算。连接后自动同步时间。

**使用范围**　地图覆盖珠海及周边部分区域。板载道路底图编入固件，SD 卡缓存最近路线。路网数据可能缺失或过时，桥隧、口岸、步道等路段请遵守现场通行标志。当前验证包括实机蓝牙、校时、定位，以及七组地标算路和路线包回归，尚未逐条实骑验证。

## 从源码构建

克隆仓库后在根目录执行以下命令。仓库包含路网数据，无需额外下载地图。未包含个人签名、设备数据或编译产物。

### 码表固件

需要 Python 3 和 PlatformIO。验证环境使用 Espressif 32 6.13.0、LovyanGFX 1.3.1、NimBLE-Arduino 1.4.3。

```sh
cd EdgeBoard
python3 -m venv .venv
.venv/bin/python -m pip install platformio
bash build-mac.sh
```

默认产物为 `.pio/build/gz_flash/firmware.bin`，仅含应用分区。首次烧录请先备份原固件，确认板型和分区布局后，在 EdgeBoard 下用 `PLATFORMIO_CORE_DIR="$PWD/.core" .venv/bin/pio run -e gz_flash -t upload` 上传完整工程。不要将应用文件作为整片 Flash 镜像写入。SD 卡版使用 `gz_psram`，两个版本分区表不同，切换前请阅读[广州地图安装说明](Guangzhou/README.md)。

### iPhone 应用

需要 macOS、Xcode、Rust 和 Cargo。验证环境使用 Xcode 16.4、Rust 1.93.0。先生成原生静态库，再打开 Xcode 工程。

```sh
cd EdgeRide-iOS
rustup target add aarch64-apple-ios
bash Native/build.sh
bash check-mac.sh
open EdgeRide.xcodeproj
```

在 Signing & Capabilities 选择自己的 Team，并将示例 Bundle ID 改为个人唯一标识。蓝牙联调需要真机。若要编译模拟器版本，先安装 `aarch64-apple-ios-sim` 和 `x86_64-apple-ios` 两个 Rust 目标，再运行 `bash Native/build.sh sim`。

### 回归测试

以下命令从仓库根目录执行。手机端测试会生成三组广州路线、普通和偏航重算两种精简包，再用码表的接收代码验证完整包、丢帧和损坏数据。地图测试使用上一步生成的结果。

```sh
(cd EdgeBoard && python3 tools/test-display.py)
cd EdgeRide-iOS
cargo build --release --locked --manifest-path Native/Cargo.toml
bash Tests/BRouter/test.sh
bash Tests/Preview/test.sh
```

## 地图与开源组件

- **地图数据** © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright)，按 [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/) 提供。源数据取自 [Geofabrik 广东快照](https://download.geofabrik.de/asia/china/guangdong.html)，日期为 2026-12-15。随仓库分发的派生路网、路名、地标及地图二进制数据同样使用 ODbL，代码的 MIT 许可不取代数据许可。
- **地图生成**　[提取脚本](Zhuhai/extract.py) 用 Python osmium 读取同目录的 `gd.osm.pbf`，核对 [摘要](Zhuhai/md5) 后生成 EdgeRide 路网。将生成的 roads.json 放到 EdgeRide-iOS/EdgeRide 后，运行 `python3 EdgeBoard/tools/pack-roads.py` 重建码表绘图层。BRouter 独立使用 [BRouter 1.7.10](https://github.com/abrensch/brouter/tree/v1.7.10) 从同一 PBF 生成的 E110_N20.rd5，不含额外高程数据。更新数据时需同步更新这三层。
- **手机端算路**　使用 [BRouter](https://github.com/abrensch/brouter) 的 trekking.brf 和 lookups.dat，以及 Gabriela Surita 的 [brouter-rs](https://github.com/gabisurita/brouter-rs/tree/68ff939d566c7164205e5249ee40af64871833af) Rust 移植版。保留[原生库许可](EdgeRide-iOS/Native/vendor/LICENSE)和[配置文件许可](EdgeRide-iOS/EdgeRide/BRouter/LICENSE)。与 Java 版的计算结果可能存在差异。
- **固件依赖**　[LovyanGFX](https://github.com/lovyan03/LovyanGFX) 和 [NimBLE-Arduino](https://github.com/h2zero/NimBLE-Arduino) 由 PlatformIO 获取。

### iPhone 通知（ANCS 试验版）

首次连接时允许 iPhone 共享系统通知。若未出现提示，请在 iPhone 蓝牙设置中查看已配对码表的通知共享开关，开启后重连。通知内容可能在锁屏时显示在码表上。无需在 EdgeRide App 内设置应用或联系人名单。

码表跳过 ANCS 标记为静默或已存在的通知。普通通知在顶部显示 5 秒，来电全屏显示至系统撤回或 90 秒超时，短按可隐藏。路线页进入 100 米内的转向提示时优先显示导航，消息计时继续。仅在内存处理通知，不写入骑行记录。

ANCS 不提供逐条专注模式判定。真机验收时，用同一应用的两个联系人分别发送允许和静默的消息，比较专注模式开启与关闭时的锁屏和码表表现。另测来电挂断、短按隐藏、断开重连、持续定位和轮速传感器连接。如果被专注模式抑制的通知仍弹出，说明该组合下静默标志不足以复现专注模式。
