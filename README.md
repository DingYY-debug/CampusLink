# CampusLink

Windows 校园网自动连接助手，支持多所大学的 Wi-Fi、宿舍 PPPoE 宽带、网页认证和学校客户端。内置安徽建筑大学无线网预设。使用 Windows 自带的 PowerShell 5.1 即可运行，也支持 PowerShell 7。

**自动化到哪一步？** 宿舍 PPPoE 和兼容的独立登录客户端支持一次录入、后续自动认证。网页模式可以重连已保存的 Wi-Fi 并打开认证入口，账号、验证码和二次确认需手动完成。不会把凭据发给网页或上传到 GitHub。

## 在本机录入账号

在项目目录打开 PowerShell。先连接目标网络，执行 `.\CampusLink.ps1 Scan`。下面三种方式选一条，按提示在自己电脑上输入账号和密码。输入会遮蔽，命令行中只写连接名或文件路径。省略 `-SaveLogin` 可以沿用 Windows 或客户端原有登录设置。

```powershell
# 安徽建筑大学宿舍有线，先在 Windows 创建名为“安建大宽带”的 PPPoE 连接
.\CampusLink.ps1 Ahjzu -DialEntry "安建大宽带" -SaveLogin

# 其他学校宿舍有线，使用自己的 Windows 拨号连接名
.\CampusLink.ps1 Init -DialEntry "Dorm Broadband" -SaveLogin

# 使用自己信任的 CampusLogin 单文件客户端，按提示填写运营商、账号和密码
.\CampusLink.ps1 Init -ClientPath "C:\School\CampusLogin.exe" -SaveLogin
```

初始化后运行 `.\CampusLink.ps1 Check` 预览，确认网络和登录方式正确，再运行 `.\CampusLink.ps1 Install`。已在线时跳过登录。检查和安装时请使用同一 Windows 用户和同一份配置。

| 位置 | 保存的内容 |
| --- | --- |
| 脚本目录的 `profiles.local.json` 或指定的 `-Config` | 登录方式、网络匹配条件、连接名或本地凭据编号，均为本机信息。不要提交到仓库 |
| Windows RAS | `-DialEntry -SaveLogin` 经 [RasSetCredentialsW](https://learn.microsoft.com/en-us/windows/win32/api/ras/nf-ras-rassetcredentialsw) 更新指定连接的当前用户凭据。重拨只传连接名。请确认选的是自己的 PPPoE 连接 |
| `%LOCALAPPDATA%\CampusLink\accounts\<accountId>\` | 独立客户端副本与 `account.dpapi`。账号、密码和运营商由 [Windows DPAPI](https://learn.microsoft.com/en-us/windows/win32/api/dpapi/nf-dpapi-cryptprotectdata) 按当前用户加密 |

客户端适配器仅支持能从同目录 UTF-8 `config.ini` 的 `[Account]` 节读取 `username`、`password`、`isp` 的独立 `CampusLogin.exe`。需自行提供与学校兼容的可信程序。只更改文件名不能让其他客户端兼容。使用前请确认学校允许自动认证。

客户端模式需要 NTFS 和 Windows EFS 支持。脚本会先验证客户端哈希，再创建空文件并确认文件系统加密已生效，随后写入配置。客户端退出或等待 45 秒后清理临时配置。异常关机可能留下 EFS 加密的临时文件。无法使用 EFS 时停止，不回退到未加密写入。同一 Windows 用户下的进程仍有可能读取或解密数据，第三方客户端自身的行为由其开发者决定。请自行妥善处理原客户端目录中的旧配置。

**更换或删除账号** 先执行 `.\CampusLink.ps1 Uninstall`。更换 PPPoE 凭据可在 Windows 中操作。更换客户端账号时用新的 `-Config .\new.local.json` 重新初始化，后续 Check 和 Install 也加同一参数。确认新配置有效后，移除不再使用的旧 JSON 和对应 `accountId` 目录。多个网络共用账号时不要删除仍在使用的目录。卸载任务不会自动删除本地数据或 Windows 已保存的凭据。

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

同一任务包含登录触发和每 5 分钟一次的周期触发。已有实例运行时会忽略新触发。意外退出后，任务计划程序可以在下一次触发时重新启动守护。另保留失败后每分钟重试一次、最多三次的设置。需要当前用户已登录、任务启用且电脑处于唤醒状态。此机制无法检测进程仍在运行但已卡死的情况。

**升级已有任务** 将新版脚本放回原安装目录，保留原配置。在该目录执行 `.\CampusLink.ps1 Repair`，再用 `.\CampusLink.ps1 Status` 查看任务状态和下次触发时间。曾指定 `-Config` 时，Repair 必须使用原配置路径。Repair 会重启守护并更新触发器，不改账号。新安装仍用 Install。

卸载用 `.\CampusLink.ps1 Uninstall`。仅移除当前用户的 CampusLink 任务，保留本地配置和日志。临时暂停时在任务计划程序中禁用并结束任务，单独结束进程会被再次拉起。其他校园网工具也在自动登录时，只启用一套，避免重复拨号。请勿再单独运行旧版客户端或安装程序，它们可能另外生成明文配置。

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
| `previous-run-interrupted` | 上次运行的标记未正常清理，可能发生强制退出、关机或任务重启，不代表已查明退出原因 |
| `reconnected` | 调用客户端或拨号后，在同一网络配置上复测外网通过 |
| `reconnect-offline` / `reconnect-unverified` | 重连后探测仍失败或网络已切换，继续按当前网络规则检测 |
| `config-error` / `credential-error` / `access-error` | 检查本机配置、Windows 加密用户及文件权限，不要在日志或 Issue 粘贴账号密码 |

默认在线每 900 秒检测一次，网络地址变化时提前复查。认证过期且网卡地址不变时，仍要等下一轮检测。首次失败后隔 20 秒复测，同一动作冷却 300 秒。对应字段为 `intervalSeconds`、`retrySeconds`、`cooldownSeconds`。加密客户端模式连续三次尝试后仍未恢复时，距上次尝试满一小时再试。日志中的 `login-backoff` 表示暂停重试，`client-completed` 只表示程序正常退出。网页在一次离线期间只打开一次。客户端已运行时不会强制结束。网络未识别时每 20 秒重新检查。多个物理连接同时在线时暂停操作。

调用客户端或拨号完成后，守护和 Once 都会等待一个复测间隔再检查互联网连通性。网页认证仍需手动完成。日志位于 `%LOCALAPPDATA%\CampusLink\status.log`，正常运行时定期记录状态，达到 1 MiB 后保留一份旧日志。脚本不改系统代理、DNS、路由和防火墙。请勿提交本地配置、客户端、日志或账号信息。

## 开发与测试

运行 `.\tests\Test-CampusLink.ps1`。离线测试覆盖配置、网络识别、状态转换、拨号条件及命令行入口，不连接真实学校认证系统。欢迎提交学校公开说明、去标识化的测试和适配建议。

[MIT License](LICENSE)
