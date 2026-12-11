# Windows Actions 打包

Windows 工作流在 Flutter Release 构建后复用 `package-local.ps1` 与 Inno Setup，生成安装器和便携包，并附带 Visual C++ 运行库及项目许可证。移除 Fastforge 安装步骤，保留现有 SDK/依赖补丁流程。

手动运行 `Build for Windows x64` 并选择目标分支即可生成两个 Actions artifacts；本次手动构建不设置发布标签。缺少安装器或便携包时工作流失败，不以空产物报告成功。使用入口见[开发指南](../development.md)。
