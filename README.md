# BMS-HUD iOS

BMS-HUD 的原生 SwiftUI 移动端。项目以 Android 版本的电池、控制器和骑行协议为移植依据，最低支持 iOS 17。

## 项目结构

- App/：SwiftUI 页面、蓝牙连接、定位、设置与本地历史记录。
- Sources/BMSCore/：跨平台协议与业务逻辑；Batteries/ 放电池和计量仪协议，Controllers/ 放控制器协议，Ride/ 放骑行、GPS 与历史备份逻辑。
- Tests/BMSCoreTests/：协议解析、通道选择、骑行算法和备份兼容测试。
- AppTests/：iOS 应用集成冒烟测试。
- project.yml：XcodeGen 工程配置。

## 构建与运行

使用 Swift 6。本机验证环境为 Xcode 26.3、Swift 6.2.4，最低部署版本为 iOS 17。直接打开 BMS-HUD.xcodeproj，选择 BMS-HUD 或 BMS-HUD-Classic scheme 即可运行。修改 project.yml 后运行 xcodegen generate；真机签名步骤见 docs/BUILDING.md。

~~~sh
brew install xcodegen
xcodegen generate
swift test --enable-code-coverage
xcodebuild -project BMS-HUD.xcodeproj -scheme BMS-HUD -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test
xcodebuild -project BMS-HUD.xcodeproj -scheme BMS-HUD-Classic -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
~~~

swift test 运行核心库测试；xcodebuild ... test 还会构建 App 并运行 iOS 冒烟测试。BMS-HUD 使用原生导航，BMS-HUD-Classic 使用经典标签栏布局。

两个目标使用独立的 Bundle ID（com.boos4721.bmshud 和 com.boos4721.bmshud.classic），可以同时安装。设置、历史数据库及钥匙串服务分别隔离，通过设置页的 JSON 备份交换历史记录。

## 离线演示

点击右上角「+」→「演示数据」，可查看动态车速、电池和控制器仪表、示例骑行轨迹及测速历史；点击「退出演示」恢复真实数据。演示记录只存在于内存，不写入历史数据库。连接设备或启动真实骑行、测速会先退出演示。

## 协议与控制器

目录目前包含 12 种电池/计量仪配置和 16 种控制器配置。甲胄（Jiazhou）归入控制器协议，通过单独的解析器接收遥测；尚未实车标定的读数会保留原始值并标记为未标定，不参与可信电气数值计算。协议字典和设备名称匹配规则见 Sources/BMSCore/Catalog.swift。

甲胄前台轮询间隔为 500 ms，4 秒未收到有效遥测时清除旧读数并重新握手。电池和控制器各自维护连接与数据有效性。仅连接控制器时可通过 GPS、手机运动检测自动识别骑行，也可手动记录；缺少电池数据时能耗保持为 --。

配置和解析测试不等同于实车兼容认证。型号限制见 docs/COMPATIBILITY.md，实车步骤见 docs/JIAZHOU-VALIDATION.md。

## 权限与数据

蓝牙权限用于扫描、连接电池和控制器；定位与运动权限用于车速、主动骑行轨迹和自动骑行识别。轨迹后台采集仅在骑行记录期间启用。设置、设备标识和历史记录保存在本机；用户可从设置页导入或导出 JSON 备份。模拟器可以启动界面，但真实 BLE 协议和定位表现需用 iPhone 与车辆设备验证。

历史备份兼容 Android bms-hud-history-backup V1。内部轨迹使用 WGS-84，Android 备份边界转换 GCJ-02。iOS 扩展字段保留缺失能耗和单控制器的速度曲线；Android 导入后再导出可能丢弃这些扩展字段。

## 交付状态与来源

自动化检查、覆盖率与待完成项见 docs/VALIDATION.md。上游提交和许可来源见 docs/UPSTREAM.md。实体设备握手、甲胄缩放标定、后台持续运行及完整 Android 功能对照仍需要逐项验收。
