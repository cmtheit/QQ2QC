# QQ2QC

把 QQ 改成 QC 的脚本，在你想以 QC 而非 QQ 的名称来运行 QQ 的时候。

一个自包含的 shell 脚本，适用于 macOS 上 App Store 版的 QQ。改完之后：

- 访达、启动台、程序坞、菜单栏里显示的名字是 **QC**
- 可执行文件是 `QC.app/Contents/MacOS/QC`，活动监视器里的进程名也是 **QC**
- 聊天数据不受影响（bundle ID 没变，用的还是同一个沙盒容器）

## 用法

```bash
git clone https://github.com/cmtheit/QQ2QC.git
cd QQ2QC

sudo ./qq2qc.sh            # 转换：/Applications/QQ.app -> /Applications/QC.app
sudo ./qq2qc.sh restore    # 还原为原版 QQ.app
./qq2qc.sh status          # 查看当前状态
```

也可以不下载，直接运行：

```bash
curl -fsSL https://raw.githubusercontent.com/cmtheit/QQ2QC/main/qq2qc.sh | sudo bash
curl -fsSL https://raw.githubusercontent.com/cmtheit/QQ2QC/main/qq2qc.sh | sudo bash -s restore
```

选项：

| 选项 | 说明 | 默认值 |
|---|---|---|
| `-n NAME` | 新名字 | `QC` |
| `-a PATH` | 原版 QQ.app 的路径 | `/Applications/QQ.app` |

运行前请先退出 QQ。如果报 `Operation not permitted`，到「系统设置 → 隐私与安全性 → App 管理」里给你用的终端打开权限。

## 它做了什么

1. 校验 `/Applications/QQ.app` 是签名有效的原版
2. 复制一份，在副本里：
   - `Info.plist`：`CFBundleDisplayName`、`CFBundleExecutable` 改为 `QC`
   - `MacOS/QQ` 重命名为 `MacOS/QC`
   - 各语言的 `InfoPlist.strings`：`CFBundleName`、`CFBundleDisplayName` 改为 `QC`
3. 用原版的 entitlements 对最外层重新做 ad-hoc 签名
4. 原版移到 `/Applications/.QQ.app.qq2qc-backup`（隐藏，供 `restore` 使用），新版放到 `/Applications/QC.app`

## 为什么要这么做

**为什么必须重新签名？** App Store 版 QQ 运行在 App 沙盒里。每次启动时，系统的 `secinitd` 会在建立沙盒前校验签名，而 `Info.plist` 是签名的一部分。只要改了它（改可执行文件名必须改 `CFBundleExecutable`），启动就会被拒绝（`-67030 errSecCSInfoPlistFailed`），进程直接崩溃在 `_libsecinit_appsandbox`。

**为什么不改 `Info.plist` 里的 `CFBundleName`？** QQ 是 Electron 应用。Electron 用 `CFBundleName` 拼出 `<CFBundleName> Helper.app` 来找子进程，改成 QC 就会去找不存在的 `QC Helper.app`，启动即崩溃（`Unable to find helper app`）。菜单栏等处显示的名字来自 `InfoPlist.strings`，所以只改那里就够了。

**为什么只重签最外层？** 里面的 Helper、`QQNT.framework` 等都没有改动，原签名仍然有效；主程序带有 `disable-library-validation`，可以加载它们。这样改动最小。

## 注意事项

- 签名者从腾讯变为 ad-hoc。首次启动时如果系统提示与之前打开的版本不同，选择打开即可。
- App Store 更新 QQ 后会变回原版，需要重新运行脚本。
- 非腾讯官方工具，修改第三方应用的风险自负。

测试环境：macOS 26.6.2，QQ 7.0.5 (55173)。
