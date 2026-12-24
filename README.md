<p align="center">
  <img src="Docs/Tenon.png" width="80" height="80" alt="Tenon 应用图标">
</p>

<h1 align="center">Tenon</h1>

<p align="center">在 Mac 菜单栏保护常用的外接硬盘，减少误推出和误抹盘。</p>

<p align="center">
  <img src="https://img.shields.io/badge/platform-macOS%2014%2B-27272a?style=flat&labelColor=18181b" alt="支持 macOS 14+">
  <img src="https://img.shields.io/badge/Swift%206-zero%20dependencies-ea580c?style=flat&labelColor=18181b" alt="Swift 6 零第三方依赖">
  <a href="#保护范围"><img src="https://img.shields.io/badge/Protection-Eject%20%C2%B7%20Erase%20%C2%B7%20Terminal-0969da?style=flat&labelColor=18181b" alt="防误推出、防误抹盘、终端防误操作"></a>
  <img src="https://img.shields.io/badge/version-1.7.0%20Beta%202-52525b?style=flat&labelColor=18181b" alt="版本 1.7.0 Beta 2">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0%20%2F%20Commercial-2da44e?style=flat&labelColor=18181b" alt="GPL-3.0 与商业双授权"></a>
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English</a>
</p>

![左侧是「素材库」的防误推出状态，右侧是主动安全推出时的确认窗口](Docs/Panel-zh.png)

把项目、照片或素材放在外接盘上时，误点访达侧边栏的推出按钮可能中断工作。选好要保护的盘后，Tenon 会在运行期间拒绝普通的卸载和推出请求。要带走硬盘，点「安全推出一次…」即可。下次接入时，保护会自动恢复。

**基础防误推出无需管理员权限、完全磁盘访问权限或系统扩展。** 弹窗防护和终端确认可以按需配置。

## 安装与首次打开

需要 **macOS 14 或更高版本**。当前版本使用临时签名，尚未经过 Apple 公证。

1. 解压 ZIP 包，或[从源码构建](#构建与测试)，得到 `Tenon.app`。
2. 在访达中按 `Shift + Command + G`，输入 `~/Applications/` 并回车，打开**个人「应用程序」文件夹**。将 `Tenon.app` 拖到这里，以便使用终端防误操作。
3. 双击打开 `Tenon.app`。Tenon 常驻菜单栏，启动时不会弹出主窗口。看到硬盘图标就可以[添加磁盘](#快速开始)，无需更改系统安全设置。

如果 `~/Applications/` 不存在，在访达中按 `Shift + Command + H` 打开个人文件夹，新建名为 `Applications` 的文件夹。

### 如果 macOS 阻止首次打开

> **如果系统提示应用已损坏、含有恶意软件或会损坏电脑，请停止安装。** 可对照 [Apple 的安全警告示例和设置截图](https://support.apple.com/zh-cn/102445)。

如果提示**无法验证开发者**，或 Apple **无法检查 Tenon 是否含有恶意软件**，请先关闭提示。只有在确认来源可信、文件未被篡改时，才继续操作。

1. 打开 **系统设置 → 隐私与安全**（部分版本叫「隐私与安全性」），向下滚动到「安全性」。
2. 找到写有 **Tenon** 的拦截提示，点 **「仍要打开」**。若先显示「打开」，点它后再选「仍要打开」。
3. 核对应用名称，按系统提示完成身份验证并确认打开。此操作只允许 Tenon 运行，弹窗防护需要[单独授权](#保护范围)。

**找不到「仍要打开」？** 这个按钮通常在尝试打开应用后[保留约一小时](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac)。若已超时，再次双击 `Tenon.app` 后回到系统设置。若 Mac 由单位管理且该选项不可用，请联系管理员。

## 快速开始

1. 接上硬盘，点菜单栏的硬盘图标，选择「添加磁盘…」。
2. 在「其他磁盘」中找到目标，点「添加保护」。
3. 回到菜单栏面板，确认盘名下方显示绿色的「防误推出」。以后添加其他盘，可以右键点菜单栏图标，选择「管理磁盘…」。

点面板右上角的齿轮打开设置。在「通用」中可以开启「登录时自动启动」，也可以将界面语言从「跟随系统」切换为简体中文或 English。

## 安全推出与暂停保护

| 你想做什么 | 操作 |
| --- | --- |
| 拔下硬盘 | 保存文件，点「安全推出一次…」并确认。等系统提示推出成功再拔线。 |
| 临时维护 | 在「设置 → 磁盘」关闭对应开关，选「暂停 10 分钟」。可随时点「立即恢复」。 |
| 长期停用 | 在同一位置选择「持续关闭…」。重新接入硬盘后仍保持关闭，直至手动开启。 |

一块硬盘可以有多个宗卷，在访达中显示为多个磁盘。**保护按宗卷设置，安全推出会影响整块硬盘。** 如果同一块硬盘还有其他受保护的宗卷，先暂停这些宗卷，再对目标宗卷使用「安全推出一次…」。

## 保护范围

| 功能 | 工作方式 |
| --- | --- |
| 访达抹盘防护 | 在「通用」中单独开启。授权后，识别到受保护盘的抹盘窗口时尝试点「取消」。 |
| 磁盘工具防护 | 授权后，尝试取消针对受保护目标的抹掉、分区、删除宗卷和恢复操作。 |
| 终端防误操作 | 接入后，新开的交互式 zsh 终端会针对**所有磁盘**的部分危险命令要求输入四位确认码。直接回车会取消。 |
| 身份验证 | 暂停、关闭保护或正常退出等操作，默认需要通过 Touch ID 或其他系统验证。 |
| 最近记录 | 本机最多保留 100 条危险操作记录，包括时间、来源、目标和结果，不保存完整命令。 |

「设置 → 增强保护」中的总开关默认开启。访达和磁盘工具的弹窗防护共用一项权限。若显示「权限未生效」，按[权限说明](Docs/Guide.md#访达抹盘防护)允许 Tenon 控制其他应用。权限生效后，两个页面的提示都会自动消失。只用基础防误推出可以跳过这一步。

终端检查需要单独接入。Tenon 会先备份 `~/.zshrc`，再写入配置。**暂停单个宗卷的保护或退出 Tenon 后，已接入的终端仍会检查命令。** 使用 `sudo`、绝对路径或脚本可能绕过检查。

> **如果抹盘窗口仍然打开，请立即点「取消」。** Tenon 无法阻止所有强制操作，也无法防止拔线、断电或误删文件。重要数据请另存一份到独立设备。

[使用与权限说明](Docs/Guide.md) · [保护边界与实测结果](Docs/Protection.md) · [图标与界面](Design.md)

## 构建与测试

在项目根目录使用 **Swift 6** 构建，无需第三方库。

```sh
Scripts/build.sh release
```

构建完成后，按[安装说明](#安装与首次打开)将 `dist/release/Tenon.app` 拷贝到个人「应用程序」文件夹。重新构建后，弹窗防护可能需要重新授权。

<details>
<summary>运行测试与查看发布配置</summary>

测试需要 Python 3。先完成上面的构建，再运行以下命令。

```sh
Scripts/test.sh
python3 Scripts/test-images.py --bundle dist/release/Tenon.app
python3 Scripts/test-terminal.py dist/release/Tenon.app
```

磁盘测试使用临时 APFS 镜像，终端测试使用模拟命令。请勿用真实数据盘测试抹掉、分区或强制卸载。

[调试与项目结构](Docs/Guide.md#开发与测试) · [发布者配置](Docs/Guide.md#发布者配置)

</details>

## 授权

Tenon 采用双授权。除另有说明外，可选择其中一种。

- **[GNU GPL v3](LICENSE)**（`GPL-3.0-only`）允许商业使用。对外分发时须遵守 GPL，包括适用的源码提供义务。
- **[商业许可](COMMERCIAL.md)** 适用于需要闭源集成或分发、无法按 GPL 条件交付的场景。请先取得书面授权。

商业许可与贡献协议请联系 [shy3130@qq.com](mailto:shy3130@qq.com)。版权及第三方材料说明见 [NOTICE](NOTICE)。

## 参与贡献

首次提交 PR 前，请阅读[贡献指南](CONTRIBUTING.md)与[贡献者许可协议](CLA.md)，并在 PR 评论区按提示回复完成签署（同意贡献代码并允许项目方后续变更许可证或用于商业版本）。每次提交均须使用 `git commit -s` 添加本人的 `Signed-off-by` 署名。

## 社区

本开源项目已链接并认可 [LINUX DO 社区](https://linux.do/)。
