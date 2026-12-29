# Whjstc Tap

## uu-clipboard-fix

修复网易 UU 远程在 macOS 剪贴板中添加空文件后，截图粘贴成文件的问题。在需要粘贴截图的 Mac 上安装，需要 Homebrew 和支持 Swift 6 的 Xcode 或命令行工具。

```sh
brew install whjstc/tap/uu-clipboard-fix
brew services start whjstc/tap/uu-clipboard-fix
```

服务在当前用户登录时启动。如果 macOS 询问剪贴板访问权限，请选择允许。只想在本次远控时使用，也可以直接在终端运行 `uu-clipboard-fix`，按 Ctrl+C 退出。

程序监听 UU 主控端和被控端的 Clipboard 目录，空闲时每秒检查一次剪贴板变化。仅当名称为 `.uuremote_aeawu` 加数字的零字节占位文件和一张可读取的 PNG、TIFF 或 JPEG 同时存在时，才把原图写回本机剪贴板。程序不保存截图，也不清理剪贴板历史。

可继续开启 UU 的双向剪贴板同步。修复时使用 macOS 的 `currentHostOnly`，苹果通用剪贴板不会转发这次写回。UU 自行处理同步，工具对重复回写限流。遇到真实路径、文件名、文件承诺、多文件或未知格式时，工具跳过整次修复。如果 UU 把图片文件和截图表示得完全一样，程序无法区分两者。

### 停止服务与卸载

停止后台服务并取消登录自启，保留程序供以后使用。

```sh
brew services stop whjstc/tap/uu-clipboard-fix
```

如需卸载，停止服务后再执行以下命令。设置 `HOMEBREW_NO_AUTOREMOVE=1` 可避免这次卸载时自动清理其他依赖。

```sh
HOMEBREW_NO_AUTOREMOVE=1 brew uninstall whjstc/tap/uu-clipboard-fix
```

## How do I install these formulae?

`brew install whjstc/tap/<formula>`

Or `brew tap whjstc/tap` and then `brew install <formula>`.

Or, in a `brew bundle` `Brewfile`:

```ruby
tap "whjstc/tap"
brew "<formula>"
```

## Documentation

`brew help`, `man brew` or check [Homebrew's documentation](https://docs.brew.sh).
