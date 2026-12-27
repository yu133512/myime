# MyIME 打字联想

`association.txt` 由 `scripts/build_association.py` 从固定版本的 wanxiang-mini 词库生成，两端使用同一份文件（`android/app/src/main/assets/association/`、`ios/Packages/HamsterKit/Sources/Association/`）。词库来自万象拼音，按 CC BY 4.0 使用，此处只保留词语之间的先后关系。

每行是 `前文<TAB>后文 后文 …`，后文按频率从高到低排列；各行按 UTF-8 字节排序，程序直接二分查找。

两端规则相同：

- 只看刚上屏的连续汉字，从最后 4 个字开始找，找不到再缩短；只有没有更长的结果时才按最后 1 个字找。
- 每次上屏都在本机记下“前词 → 后词”和次数。用过 2 次及以上的排在最前，只用过 1 次的排在内置的前 3 个之后。
- 最多记 5000 对，满了先丢用得最少、最久没用的。
- 密码框不联想；要求不做个性化学习的输入框（安卓）只联想、不记录。
- 习惯只存在本机，不联网，不进入系统备份、词库同步文件和 AI 请求。
