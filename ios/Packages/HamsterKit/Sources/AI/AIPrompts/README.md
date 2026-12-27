# AI 助手共用协议

`prompts.json` 的 `version` 是提示词协议版本，`actions` 的键是 `polish`、`correct`、`translate`、`reply`，以及语音整理用的 `dictation`。默认分隔符为 `<<<MYIME_TEXT>>>` 和 `<<<END_MYIME_TEXT>>>`。若原文含任一分隔符，依次尝试在 `MYIME_TEXT` 后添加 `_1`、`_2` 等，直到两个标记都未出现在原文中。用它们替换系统提示的 `{start}` 和 `{end}`。用户消息在起始标记后、结束标记前各加一个换行，保留原文所有字符。

请求为非流式 `POST {base}/chat/completions`，JSON 只含 `model` 和 `messages`（`system`、`user` 各一条）。语音整理在「语音整理关闭深度思考」开启时（默认开启）另加 `"thinking": {"type": "disabled"}`，其他动作不加。服务因此返回 400 或 422 时，去掉该字段重发一次；成功后，应用退出前对同一地址和模型不再加该字段。读取首个 `choices` 的 `message.content`。先检查 `finish_reason`，再移除推理标签内容、外围空白和可选的外围代码围栏。`reply` 返回恰好三条非空字符串，其他动作返回一个字符串。`dictation` 的结果不经预览直接插入，因此长度与原文相差过大时放弃结果，保留原文。

`cases.json` 记录 `name`、`action`、`input`、`request`、HTTP `status` 和 `response`，以及预期的 `result` 数组或 `error` 错误分类。样例使用虚构输入和模型。iOS 打包副本由 `scripts/tests/check_step1.py` 按字节校验。

## 获取模型列表

用户点「获取模型」时发送 `GET {base}/models`，只带 Key，不带正文。地址和 Key 取自输入框，可以尚未保存；Key 留空时，仅当主机与已保存的相同才使用已保存的 Key。读取 `data` 数组中的 `id`，去掉外围空白、重复项和不可用的名称（规则同下面的模型名），按字母排序后让用户选择。

## 分享配置的文件

UTF-8 编码的 JSON，文件名为 `MyIME-AI配置.json`，不超过 16 KB：

```json
{"format": "myime-ai-config", "version": 1, "address": "https://api.example.com/v1", "model": "model-a", "key": "可选"}
```

`key` 是明文，只在用户选择包含时写入。导入时忽略未知字段，拒绝其他 `format` 或 `version`、空的或超过 200 个字符的模型名、含控制字符的模型名，并按平时的规则检查地址和 Key。保存前必须向用户显示地址和模型名并取得确认。文件没有 `key` 且主机改变时，删除原来的 Key。
