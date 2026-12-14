# CampusLink

Windows 校园网自动连接助手，支持多所大学的 Wi-Fi、宿舍 PPPoE 宽带、网页认证和学校客户端。内置安徽建筑大学无线网预设。使用 Windows 自带的 PowerShell 5.1 即可运行，也支持 PowerShell 7。

**自动化到哪一步？** Windows 能用已有配置拨号时，可以自动恢复宿舍宽带。无线网能自动重连已保存的 Wi-Fi，检测到外网不通时打开认证入口。需要输入账号、验证码或选择运营商的步骤由本人完成。脚本不接收、不存储、不提交校园网密码。

## 安徽建筑大学

依据学校的[新宿舍网通知](https://www.ahjzu.edu.cn/xxgkw/_t88/2026/0907/c4797a273691/page.htm)、[宿舍网上网认证手册](https://www.ahjzu.edu.cn/_upload/article/files/63/75/ce7e417649ac9bb51fc858aab9c5/dace576f-1228-424f-9eae-e14874c1fd26.pdf)和[公共无线网接入说明](https://www.ahjzu.edu.cn/xwzx/9013/list.htm)整理。本项目由社区维护，与学校无隶属关系。学校调整入口时以校方通知为准。

| 使用位置 | 已支持的接入方式 | CampusLink 的动作 |
| --- | --- | --- |
| 宿舍有线宽带 | Windows PPPoE | 调用用户指定的已有拨号连接 |
| 宿舍无线 | `安建大宿舍-5G`、`安建大宿舍-2.4G` | 按手册打开 `3.3.3.3` 触发网络认证 |
| 公共无线 | `ahjzu_5G`、`ahjzu_2.4G` | 打开 `172.16.254.37` |
| 办公区有线 | [办公网络接入说明](https://www.ahjzu.edu.cn/xwzx/9012/list.htm) | 参照学校说明认证，可使用通用监测模式 |

先[下载源码 ZIP](https://github.com/DingYY-debug/CampusLink/archive/refs/heads/main.zip)并解压到固定的个人目录，或运行 `git clone https://github.com/DingYY-debug/CampusLink.git`。在含有 `CampusLink.ps1` 的目录打开 PowerShell。下列初始化方式**选一种**，每种都会新建 `profiles.local.json`，已有文件不会被覆盖。

### 宿舍有线宽带

1. 按校方手册完成必要的运营商绑定。打开 Windows「设置 → 网络和 Internet → 拨号」，创建宽带 PPPoE 连接，给它起一个不含学号的名字，例如 `安建大宽带`。运营商后缀按学校手册填写。
2. 先在 Windows 中手动拨号成功一次。无人值守重拨依赖 Windows 已能独立完成认证。可以用 `rasdial.exe "安建大宽带"` 在断开时手动验证。不要把账号密码写进命令、配置或 Issue。
3. 接好宿舍网线，只保留一张已连接的物理网卡。将下方名称换成你的 Windows 拨号连接名。

```powershell
.\CampusLink.ps1 Ahjzu -DialEntry "安建大宽带"
.\CampusLink.ps1 Check
.\CampusLink.ps1 Once
```

此方式同时包含四个无线预设。脚本只在指定物理网卡接通、底层以太网没有默认网关且外网探测连续失败时调用 [rasdial](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-server-2012-r2-and-2012/ff859533%28v%3Dws.11%29)。已获得普通路由器网关时会跳过拨号。网卡标识只能识别设备，无法证明网线另一端属于学校。只在可信的宿舍线路上启用，携带设备外出前可卸载任务。

### 宿舍或公共 Wi-Fi

先在 Windows 中连接学校 Wi-Fi，确认网络来源并按学校要求完成首次认证。若要在断开时主动尝试重连当前 Wi-Fi，使用下面的命令。

```powershell
.\CampusLink.ps1 Scan
.\CampusLink.ps1 Ahjzu -AutoJoin
.\CampusLink.ps1 Check
```

只需要在已连接后检测并打开认证入口时，使用 `.\CampusLink.ps1 Ahjzu` 初始化。四个无线名称均可匹配，只有一个允许启用主动重连。Windows Wi-Fi 配置文件名需要与 SSID 一致。

学校公布的两个入口使用 HTTP，仅用于打开页面。SSID 和页面外观都不能证明网络身份。请核实最终认证页及其证书，遇到证书警告请停止并联系校方。脚本不会代填、抓取表单或绕过验证。

## 登录后自启

先用 `Check` 查看匹配结果。确认无误后执行下列命令。安装会立即启动一次，并在当前用户每次登录 Windows 后启动。

```powershell
.\CampusLink.ps1 Install
.\CampusLink.ps1 Status
```

任务以当前用户的普通权限运行，调用系统 Windows PowerShell 5.1。保留脚本所在目录。若系统策略限制注册任务，请联系管理员，或使用 `.\CampusLink.ps1 Run` 前台运行，按 Ctrl+C 停止。下载的脚本若被 Windows 阻止，请先检查来源和内容，遵守本机脚本执行策略。

卸载用 `.\CampusLink.ps1 Uninstall`。仅移除当前用户的 CampusLink 任务，保留本地配置和日志。修改配置后卸载并重新安装以加载新配置。其他校园网工具也在自动登录时，只启用一套，避免重复拨号。

## 其他学校

连上学校网络后用 `.\CampusLink.ps1 Scan` 查看本机识别结果。根据认证方式选一条命令初始化，示例地址、路径和连接名都要换成实际值。

```powershell
# 仅监测当前网络
.\CampusLink.ps1 Init
# 打开学校的 HTTPS 认证首页
.\CampusLink.ps1 Init -PortalUrl "https://login.example.edu/"
# 启动学校官方客户端，是否自动登录由客户端决定
.\CampusLink.ps1 Init -ClientPath "C:\School\Login.exe"
# 使用已配置的 PPPoE
.\CampusLink.ps1 Init -DialEntry "Dorm Broadband"
```

多个校区可参考 [profiles.example.json](profiles.example.json)，将多个条目放入本地文件的 `profiles` 数组。每条使用唯一的 `name` 和一种 `mode`。Wi-Fi 填 `ssid`，可选 `autoJoin`。普通有线网络同时填写 Windows 网络名称 `network` 和 IPv4 网关 `gateway`。拨号模式用 `adapterId` 和 `entry`。客户端模式使用 `clientPath`，网页模式使用 `portalUrl`。请只使用自己核验过的配置，客户端配置可以启动本机程序。

可通过 `-Config .\other.local.json` 指定不同配置文件。配置使用 UTF-8。自定义探测地址应返回 204 或 200 和固定短文本，禁用跳转。只要有一个符合预期就判定外网可用。外网可用不能证明特定账号的登录状态，其他隧道或被放行的探测站点可能影响结果。

## 检测与排错

| 命令或输出 | 含义 |
| --- | --- |
| `Validate` | 只校验配置和客户端路径 |
| `Scan` | 显示当前网卡和网络特征，避免公开原始输出 |
| `Check` | 预览匹配和连通性，不打开网页、不启动客户端、不拨号 |
| `Once` | 执行一轮，必要时等待复测，有可能实际连接 |
| `unmatched` | 未命中唯一配置。检查 SSID、网关、物理网卡数量或 Wi-Fi 访问权限 |
| `dial-failed-数字` | Windows 返回的拨号错误码，请先在系统里验证拨号 |
| `check-dial-credentials` | 遇到常见认证错误，本次运行暂停该连接的重拨。在 Windows 中处理后重启任务 |
| `portal-opened` / `client-started` | 已调用登录方式，后续 `online` 表示外网检测通过 |

默认在线每 900 秒检测一次，断线后隔 20 秒复测，同一动作冷却 300 秒。对应字段为 `intervalSeconds`、`retrySeconds`、`cooldownSeconds`。网页在一次离线期间只打开一次。客户端已运行时不会强制结束。网络未识别时每 20 秒重新检查。多个物理连接同时在线时暂停操作。

日志位于 `%LOCALAPPDATA%\CampusLink\status.log`，达到 1 MiB 后保留一份旧日志。脚本不改系统代理、DNS、路由和防火墙。请勿提交本地配置、客户端、日志或账号信息。

## 开发与测试

运行 `.\tests\Test-CampusLink.ps1`。离线测试覆盖配置、网络识别、状态转换、拨号条件及命令行入口，不连接真实学校认证系统。欢迎提交学校公开说明、去标识化的测试和适配建议。

[MIT License](LICENSE)
