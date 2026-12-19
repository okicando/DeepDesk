# 版本日志

## DeepDesk 0.1.0 · 2026-12-20

首个原生版本，源码标签 `deepdesk-v0.1.0`。

- iPhone、iPad 和 Mac 共用 SwiftUI 界面，支持浅色与深色模式。
- 自带 DeepSeek API Key，支持系统钥匙串、余额查询、模型选择和深度思考。
- 流式对话、停止、重新生成、Token 用量、Markdown 渲染和单会话导出。
- 合同、财报、案情与会议模板。支持本机提取 PDF 或文本、预览与撤销脱敏。
- 本机历史、搜索、改名、清除和临时对话。未保存的密钥退出前有确认提示。

已知限制包括单路生成、普通历史未额外加密、PDF 依赖文字层、API 用量以服务端账单为准。构建与测试详情见[开发记录](docs/DEVELOPMENT.md)。

## 上游基线 · 2026-12-19

保留 [deepseek-ai/chat-demo v0.1.4](https://github.com/deepseek-ai/chat-demo/tree/v0.1.4) 的历史、网页示例和 MIT 许可。原生版从独立版本号起步。
