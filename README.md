# MyIME

支持安卓和 iOS 的中文输入法，基于开源项目二次开发。开发中，名称为临时代号。

- 普通输入完全离线，无广告，不收集输入内容。
- iOS 版通过 TrollStore 安装，见 [安装说明](docs/install-ios.md)。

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

## 许可证

本仓库按 [GPL-3.0](LICENSE) 发布。上游代码与第三方组件保留各自的版权和许可证，见 `android/LICENSE`、`ios/LICENSE.txt` 和 `ios/LICENSING.md`。iOS 端内置的 [wanxiang-mini](https://github.com/imfuxiao/wanxiang-mini) 输入方案采用 CC BY 4.0。

本项目与 Trime、仓输入法的作者没有隶属关系。
