# 在 iOS 17.0 安装 MyIME

1. 在 GitHub 仓库打开 **Actions → iOS**，进入一次构建成功的运行，在 **Artifacts** 下载 `myime-ios`。解压后取出 `MyIME.ipa`，同目录的 `MyIME.ipa.sha256` 可用于核对文件。
2. 将 IPA 保存到 iPhone 的「文件」App，点击分享并选择 TrollStore，确认安装。也可以在 TrollStore 中点 **+ → Install IPA File**，选中该文件。
3. 首次打开桌面的「MyIME」，等待内置方案部署完成。如果需要手动部署，在 App 的 RIME 页面选择「重新部署」。
4. 进入 **设置 → 通用 → 键盘 → 键盘 → 添加新键盘**，添加「MyIME」。返回键盘列表，点开该键盘并开启「允许完全访问」，然后在输入时用地球键切换到它。
5. 如遇闪退，到 **设置 → 隐私与安全性 → 分析与改进 → 分析数据**，按发生时间找 MyIME 对应的 `.ips`（日志里的进程名为 `Hamster` 或 `HamsterKeyboard`），打开后点分享，存到「文件」或导出。
6. 卸载前先按需导出方案和词库。进入系统键盘列表移除对应键盘，再到 TrollStore 的应用列表确认对应的是 `app.myime.ios`，选择卸载。
