> 以下为广州单城版历史说明，模拟功能仅适用于工程版。1.1 请使用[多地区安装说明](../MultiCity/README.md)。

# EdgeRide 广州离线地图

工程分支 engineering 基于 704d52558f52c42de3d471abc67e48eaada45748，移植自 guangzhou-map 的 8c0ef1b。广州地图开发基于 cells114514/EdgeRide main 提交 a2ab4d2ff31abf8c28a413d7c683b11549a6a271。保留原仓库代码许可及第三方声明。两个环境共用广州版 App、道路数据、定位和绘图实现。

## 安装与切换

| PlatformIO 环境 | 地图区 | 应用分区 |
| --- | --- | --- |
| gz_flash | 广州数据编入 .rodata，无卡可看 | 单个 6 MiB factory，保留 NVS、SPIFFS、coredump 的原偏移，取消双 OTA |
| gz_psram | 启动读取 /maps/guangzhou.gzm 到 PSRAM | 沿用上游两个 3 MiB OTA 分区 |

板型为 LCDWiki ES3N28P，使用上游 8 MiB Flash 布局及 OPI PSRAM 设置。先完整备份设备及当前固件，核对 Flash 和分区表。切换版本用对应环境完整构建和上传，不能仅替换应用或让 5 MB 应用落在旧 3 MiB 分区。完整上传会改写分区表。无需清空全片。不要将 firmware.bin 写到地址 0。此交付没有执行上传。

从仓库根目录构建，推荐按下列顺序对照两个版本。更新原始地图后先清理 gz_flash 的构建缓存，避免汇编 incbin 仍引用旧数据。

~~~sh
cd EdgeBoard
pio run -e gz_flash -t clean
pio run -e gz_flash
pio run -e gz_psram
cd ..
python Guangzhou/tests/check.py
~~~

确认板型、备份及授权后才使用 pio run -e gz_flash -t upload 或 pio run -e gz_psram -t upload，工作目录为 EdgeBoard。产物位于 .pio/build/环境名/。SD 版关机后将 Guangzhou/maps 整个文件夹复制到兼容的 FAT32 卡根目录，不动 rides 目录。SD 文件包括 GZM1、长度和 CRC32 的 12 字节头，不能用裸 guangzhou.bin 代替。

## 手机与路线

在 macOS 进入 EdgeRide-iOS，配置 Xcode、Cargo 及 iOS Rust 目标后运行以下命令。用 Xcode 打开 EdgeRide.xcodeproj 选择签名并运行。

~~~sh
rustup target add aarch64-apple-ios
bash Native/build.sh
bash check-mac.sh
cargo build --release --locked --manifest-path Native/Cargo.toml
bash Tests/BRouter/test.sh
bash Tests/Preview/test.sh
~~~

广州版使用 WGS84 原点 113.55 E、23.35 N，X 每度 102300 米，Y 每度 110750 米。128 × 192 个 1024 米区块，绘图精度 2 米。蓝牙路线采用 GZ1/GZ2，横向每单位 2 米，纵向每单位 3 米，舍入误差每轴最多 1 米。UI15 握手后状态末字段 15 表示有底图，16 表示需发送沿途道路。旧珠海 App 仍能定位，广州路线请配套新版 App。缓存为 /gz-route.emap、/gz-prev.emap，原珠海文件不受影响。广州分支不提供珠海路线规划。地标来自 OSM，未逐个实地核对。

## 地图来源及重建

© OpenStreetMap contributors，路网、地标、地图文件按 [ODbL 1.0](https://www.openstreetmap.org/copyright) 提供。采用 [Geofabrik 广东快照](https://download.geofabrik.de/asia/china/guangdong/guangdong-261225.osm.pbf)，2026-12-25，源文件未打入源码包。按广州市行政关系 3287346 向外扩约 0.014 度，按道路首节点选取，边界不保证每条道路完整。942717 个坐标、133946 个道路对象、1065 条转向限制、19 个地标。手机沿用上游广东 E110_N20.rd5 (2026-12-15)，与绘图数据相差十天，新增或改道道路可能有差异。未重新编译 RD5。

~~~sh
python -m pip install osmium "shapely>=2"
python Guangzhou/extract.py ../gd.osm.pbf 1f4f9b22b6de15a53878d51e9c7dcc89
python EdgeBoard/tools/pack-roads.py
~~~

需要 Python 3.11+。以上会重建手机 roads.json、stops.json、测试 pairs.json 和两个底图文件。同坐标系后续更新可仅换 SD 地图，手机路网更新需重新构建 App。

## 工程版模拟

串口 P 或手机“模拟广州骑行”可回放广州塔至花城广场。用 router.py 调用实际路由库时追加 --sample 可重建内置示例。

## 验证

- PC 测试依赖 g++ 和 Python。check.py 检查分区、固件地图内容、真实绘制函数的道路段、模拟 SD 存储和 PSRAM 故障、GZ2 模拟路线分包与丢包。无 LCD 像素或性能实测。
- Windows 用实际 Rust 路由库及内置 RD5 算路。进入 EdgeRide-iOS/Native 执行 cargo rustc --release --locked --crate-type cdylib，再从仓库根执行 python Guangzhou/tests/router.py EdgeRide-iOS/Native/target/release/edge_brouter.dll。广州塔至花城广场 5479 米，广州图书馆至越秀公园 10581 米，广州东站至广州南站 31880 米。结果仅供功能回归，未实骑。
- 首次上板用 115200 串口发送大写 T，确认 GZ map=flash 或 psram、bytes=3542437。记录 loadMs 和 freePSRAM。SD 卡异常时会输出 no-sd、missing、header、size、invalid、read、alloc 或 reserve，仍可进入码表。换卡后重启。
- 打开手机离线地图，选择广州地标，发送路线预览。共享广州范围内的位置后检查周边、缩放、旋转、路名和轨迹。无地图时检查手机沿途道路降级。最后验证 SD 版在 FIT 记录中跟随导航、结束保存及重新读取。以上实机和 iOS 测试待做。
