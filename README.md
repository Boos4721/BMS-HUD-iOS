# BMS-HUD iOS

BMS-HUD 的原生 SwiftUI 移动端。项目以 Android 版本的电池、控制器和骑行协议为移植依据，最低支持 iOS 17。

## 项目结构

- App/：SwiftUI 页面、蓝牙连接、定位、设置与本地历史记录。
- Sources/BMSCore/：跨平台协议与业务逻辑；Batteries/ 放电池和计量仪协议，Controllers/ 放控制器协议，Ride/ 放骑行、GPS 与历史备份逻辑。
- Tests/BMSCoreTests/：协议解析、通道选择、骑行算法和备份兼容测试。
- AppTests/：iOS 应用集成冒烟测试。
- project.yml：XcodeGen 工程配置。

## 构建与运行

需要 Xcode 和 iOS 17 SDK。重新生成 Xcode 工程后，可在 Xcode 中打开 BMS-HUD.xcodeproj，选择 BMS-HUD 或 BMS-HUD-Classic scheme，在目标设备上运行。真机调试需在 Xcode 的 Signing & Capabilities 中选择开发团队。

~~~sh
brew install xcodegen
xcodegen generate
swift test
xcodebuild -project BMS-HUD.xcodeproj -scheme BMS-HUD -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test
xcodebuild -project BMS-HUD.xcodeproj -scheme BMS-HUD-Classic -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
~~~

swift test 运行核心库测试；xcodebuild ... test 还会构建 App 并运行 iOS 冒烟测试。BMS-HUD 使用原生导航，BMS-HUD-Classic 使用经典标签栏布局。

## 协议与控制器

目录目前包含 12 种电池/计量仪配置和 16 种控制器配置。甲胄（Jiazhou）归入控制器协议，通过单独的解析器接收遥测；尚未实车标定的读数会保留原始值并标记为未标定，不参与可信电气数值计算。协议字典和设备名称匹配规则见 Sources/BMSCore/Catalog.swift。

## 权限与数据

蓝牙权限用于扫描、连接电池和控制器；定位与运动权限用于车速、主动骑行轨迹和自动骑行识别。轨迹后台采集仅在骑行记录期间启用。设置、设备标识和历史记录保存在本机；用户可从设置页导入或导出 JSON 备份。模拟器可以启动界面，但真实 BLE 协议和定位表现需用 iPhone 与车辆设备验证。
