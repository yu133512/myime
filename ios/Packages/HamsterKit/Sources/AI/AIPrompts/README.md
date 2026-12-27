# AI 助手共用协议

`prompts.json` 的 `version` 是提示词协议版本，`actions` 的键是 `polish`、`correct`、`translate`、`reply`，以及语音整理用的 `dictation`。默认分隔符为 `<<<MYIME_TEXT>>>` 和 `<<<END_MYIME_TEXT>>>`。若原文含任一分隔符，依次尝试在 `MYIME_TEXT` 后添加 `_1`、`_2` 等，直到两个标记都未出现在原文中。用它们替换系统提示的 `{start}` 和 `{end}`。用户消息在起始标记后、结束标记前各加一个换行，保留原文所有字符。

请求为非流式 `POST {base}/chat/completions`，JSON 只含 `model` 和 `messages`（`system`、`user` 各一条）。读取首个 `choices` 的 `message.content`。先检查 `finish_reason`，再移除推理标签内容、外围空白和可选的外围代码围栏。`reply` 返回恰好三条非空字符串，其他动作返回一个字符串。`dictation` 的结果不经预览直接插入，因此长度与原文相差过大时放弃结果，保留原文。

`cases.json` 记录 `name`、`action`、`input`、`request`、HTTP `status` 和 `response`，以及预期的 `result` 数组或 `error` 错误分类。样例使用虚构输入和模型。iOS 打包副本由 `scripts/tests/check_step1.py` 按字节校验。
