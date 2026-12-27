# MyIME

支持安卓和 iOS 的中文输入法，基于开源项目二次开发。开发中，名称为临时代号。

- 普通输入完全离线，无广告，不收集输入内容。
- 26 键和九宫格拼音，离线语音输入，剪贴板历史，双端词库导出与合并。
- 可选的 AI 润色、纠错、翻译和聊天回复，使用自己填写的接口，点击后才联网。配置可以分享给其他 MyIME 用户，两个平台通用。
- 语音说完后可用同一接口自动改错字、补标点，可关闭。
- 安装说明：[安卓](docs/install-android.md)、[iPhone（TrollStore）](docs/install-ios.md)。[隐私说明](docs/privacy.md)。

## 目录

| 目录 | 内容 | 上游 |
|---|---|---|
| `android/` | 安卓端 | [osfans/trime](https://github.com/osfans/trime) v3.3.13（`b5cad1a`） |
| `ios/` | iOS 端 | [imfuxiao/Hamster](https://github.com/imfuxiao/Hamster)（`6fdc80b`） |
| `scripts/` | 打包与检查脚本 | |

获取源码时需要带上子模块：

```sh
git clone --recurse-submodules <仓库地址>
```

## 安卓正式包

在 `android/` 目录运行 `./gradlew :app:assembleRelease` 得到未签名的包，再用 [`scripts/sign_android.ps1`](scripts/sign_android.ps1) 签名。密钥不在仓库里，自行编译时请使用自己的密钥。

## 许可证

本仓库按 [GPL-3.0](LICENSE) 发布。上游代码与第三方组件保留各自的版权和许可证，见 `android/LICENSE`、`ios/LICENSE.txt` 和 `ios/LICENSING.md`。iOS 端内置的 [wanxiang-mini](https://github.com/imfuxiao/wanxiang-mini) 输入方案采用 CC BY 4.0。

本项目与 Trime、仓输入法的作者没有隶属关系。
