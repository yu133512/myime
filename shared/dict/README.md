# MyIME 词库同步文件

两端使用 librime 原生 UTF-8 用户词典快照。分享时命名为 `MyIME-词库-YYYYMMDD.txt`，文件大小上限为 50 MiB。文件包含打字学到的词，是未加密文本，只发给自己。

头部包含 `#@/db_type<TAB>userdb`、`#@/db_name<TAB>wanxiang.userdb` 和 `#@/user_id<TAB>用户标识`。librime LevelDB 版本也可能原样写出 `wanxiang`，两种名称都表示同一本万象用户词典。词条为以制表符分隔的编码、词语和 `c=… d=… t=…` 计数。

`sample.userdb.txt` 包含三条虚构词。输入 `miaoshufa` 可查找“喵输法”。
