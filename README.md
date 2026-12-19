<div align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/Mac-128.png" alt="DeepDesk 图标" width="100" />
  <h1>DeepDesk</h1>
  <p>用自己的 DeepSeek API Key，在 iPhone、iPad 和 Mac 上审阅合同、核对财报、整理案情与会议纪要。</p>
  <p><strong>SwiftUI · iOS / iPadOS 17+ · macOS 14+ · MIT</strong></p>
  <p><a href="#快速开始">快速开始</a> · <a href="#费用与数据">费用与数据</a> · <a href="docs/DEVELOPMENT.md">开发记录</a> · <a href="CHANGELOG.md">版本日志</a></p>
</div>

DeepDesk 是基于 [deepseek-ai/chat-demo](https://github.com/deepseek-ai/chat-demo) 二次开发的**非官方开源客户端**。应用直连 DeepSeek 开放平台，无需搭建中转服务。客户端免费，模型调用从你自己的 API 账户按量扣费。官方聊天应用的额度与 API 账户分开，API 仍有余额、限速和服务可用性约束。

<p align="center">
  <img src="docs/screenshots/mac.png" alt="Mac 首页的输入框和四个工作模板，侧栏为示例对话" width="88%" />
</p>
<p align="center">
  <img src="docs/screenshots/iphone.png" alt="iPhone 浅色模式下的工作模板和输入框" width="34%" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/ipad.png" alt="iPad 深色模式下的对话侧栏和工作台" width="51%" />
</p>

## 快速开始

**从源码运行**需要安装完整的 Xcode 和相应平台 SDK。原生应用没有第三方依赖，也不需要配置 Node.js。

```sh
git clone https://github.com/okicando/DeepDesk.git
cd DeepDesk
open DeepDesk.xcodeproj
```

1. 在 Xcode 选择 `DeepDesk` 方案和 `My Mac` 或 iPhone / iPad 模拟器，按 `⌘R` 运行。真机运行需在 Signing & Capabilities 中选择自己的 Team，必要时更换 Bundle Identifier。
2. 在 [DeepSeek 开放平台](https://platform.deepseek.com/api_keys) 创建 API Key。点首页「配置 API Key」，粘贴到安全输入框。
3. 点「验证并查余额」检查账户，再点「保存密钥」和「完成」。验证只访问[余额接口](https://api-docs.deepseek.com/zh-cn/api/get-user-balance/)，可跳过。保存密钥不会自动发送已有草稿。
4. 选模板或直接提问，确认内容后点发送。Mac 的主回车和小键盘 Enter 都可以发送，`⌘Enter` 仍可用。`Shift+Enter` 在光标处换行。选中文输入法候选字时，回车只确认输入。`⌘N` 新建对话，`⌘,` 打开设置。顶部菜单可切换模型。

在本机用命令行构建并打开 Mac 版也可以运行以下命令。

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project DeepDesk.xcodeproj -scheme DeepDesk -configuration Release \
  -destination 'platform=macOS' -derivedDataPath build/mac CODE_SIGN_IDENTITY=- build
open build/mac/Build/Products/Release/DeepDesk.app
```

该命令用于本地临时签名构建。项目未提供经过 Apple 公证的安装包。重新构建或更换签名后，macOS 可能再次请求访问应用的钥匙串项目。

## 一次材料审阅

以合同为例，先点「合同审阅」生成可编辑提问，补充你代表的签约方和适用法域，再点回形针导入文件。核对本机提取的文字，尤其是表格、数字和 PDF 页码。点盾牌预览脱敏结果，人工检查后再发送。回答中的原文位置、法规和金额都需要对照原材料核实。

| 场景 | 模板要求模型整理的内容 |
| --- | --- |
| 合同审阅 | 条款原文、风险排序、影响与建议改写 |
| 财报分析 | 报告期、币种和单位、计算过程、异常与待查原因 |
| 案情梳理 | 时间线、当事人主张、争议焦点、证据缺口 |
| 会议纪要 | 决议、未决问题、负责人、截止时间 |

- **材料导入**支持 PDF 文字层、TXT、Markdown 和 CSV。单文件最多 10 MiB，提取上限 50,000 字符，PDF 最多 200 页，页码标记计入字符数。文本请使用 UTF-8 或带 BOM 的 UTF-16。遇到空白页、无文字层、复制受限或超出上限时会提示，扫描件需要先做 OCR。
- **会话标题**取自材料里第一行有效内容，自动略过「【材料】」、PDF 页码和内置模板。同名会话加编号，例如「采购协议（2）」。旧版自动生成的占位标题会在打开新版时修复，无需重发材料。
- **本机脱敏**按格式识别常见邮箱、中国大陆手机号、身份证号和长银行卡号，支持预览和撤销。可能遗漏、误判，姓名、公司、地址与案情等仍需手动处理。撤销入口保留到下一次编辑。
- **对话**支持流式输出、深度思考、停止、重新生成最后一条回答、Markdown 表格和代码复制。一次只生成一条回复，可在生成期间切换普通对话。可搜索标题和问答正文，重命名、删除或导出单个对话。
- **普通草稿**按会话自动保存。重启会恢复上次正在编辑的草稿，其他草稿可在各自会话中找回。新对话的第一条消息也能恢复，无需先发送。发送、清空输入框或删除会话会移除对应草稿。
- **临时对话**可从侧栏或右上角菜单开启。临时消息和草稿不写入应用历史或草稿文件，退出后不会恢复。已发送的内容仍会传到 DeepSeek，手动复制或导出的内容也会留在剪贴板或文件中。

### 深度思考与联网

点输入框里的「深度思考」，发送后会自动预览模型返回的思考过程。回答正文开始时，预览会收起并显示用时。点标题可展开或收起本轮详情，手动展开后不会随正文出现而收起。

联网默认关闭。点「智能搜索」开启，再点一次关闭，或点旁边的下拉箭头选择联网方式。切换会话或重启应用后，联网恢复关闭。联网使用同一把 API Key，选择 Pro 时需确认切换到 Flash 才能开启。

| 联网方式 | 模型可用的工具 |
| --- | --- |
| 关闭联网 | 本轮不发起新的网页搜索或读取。 |
| 智能搜索 | 模型按需搜索或阅读链接。与「深度思考」同时开启时，模型可分步搜索、打开结果并在网页内查找。 |
| 只读链接 | 仅允许读取当前提问中的网址。服务端最多考虑前 10 个不同的网址，具体读取哪些由模型决定。 |

搜索和网页读取由 DeepSeek 服务端执行。按[官方联网工具说明](https://api-docs.deepseek.com/zh-cn/guides/web_tools/)，模型决定何时使用工具。即使明确要求联网，也可能没有发起搜索。「只读链接」不会主动搜索。

- **核对检索**。展开「联网搜索」或「已思考」查看当轮搜索词。回答下方分别标出网页总数和实际引用数，点开可查看来源与可识别的发布日期。开启智能搜索却没收到本轮搜索记录时，会显示「本轮无搜索记录」。旧会话中的网页可能继续被引用。
- **核对时间**。询问「今天的日期」「现在几点」等问题时，提问下方会标出发送时的设备时间和 UTC 偏移。设备与北京时刻不同时，另列北京时间。其他提问可点回答下方的 token 用量查看发送时间。设备时钟可能有误，网页发布日期也无法证明当前时刻。
- **访问网页**。客户端不会为展示来源自动加载外部网页。点引用角标或来源列表中的条目会打开外部网页，请先核对域名。

<p align="center">
  <img src="docs/screenshots/thinking-live.png" width="31%" alt="思考预览与检索进度" />
  <img src="docs/screenshots/web-reply.png" width="31%" alt="回答与引用角标" />
  <img src="docs/screenshots/web-sources.png" width="31%" alt="网页来源" />
</p>

上图为 0.1.4 的虚构数据演示。点「已思考」可[展开查看各步过程](docs/screenshots/thinking-expanded.png)。另见 0.1.5 的[发送时间与搜索状态](docs/screenshots/time-no-search.png)、[搜索词](docs/screenshots/time-search.png)和[网页发布日期](docs/screenshots/time-sources.png)模拟示例。

### 公式阅读

行内公式支持 `\(…\)` 和 `$…$`，独立公式支持 `\[…\]` 和 `$$…$$`。可横向滚动查看长公式，点右侧按钮复制公式源码。当前支持常见分式、上下标、根号和数学符号，复杂的 LaTeX 环境可能显示原文。复制整条答复或导出 Markdown 会保留原始标记，便于粘贴到其他编辑器。

<img src="docs/screenshots/formulas.png" alt="Mac 上的增长率、净现值和总体标准差公式排版示例" width="500" />

## 费用与数据

默认模型为 `deepseek-flash`，可切换到 `deepseek-v4-pro`。默认关闭深度思考。若 API 返回用量，回答下方会显示 token 总数。点按总数可查看输入和输出明细，Mac 上也可悬停查看。多轮对话会重复发送历史上下文，重新生成会发起新请求，停止生成也可能已有用量。价格和限制请以[模型与价格](https://api-docs.deepseek.com/zh-cn/quick_start/pricing/)与[开放平台账单](https://platform.deepseek.com/)为准。

按[官方联网工具计费说明](https://api-docs.deepseek.com/zh-cn/guides/web_tools/#用量与计费)，搜索和抓取工具目前不单独收费，模型各步消耗的 token 仍会计费。服务端返回工具用量时，点按 token 总数可查看搜索和网页读取次数。

| 数据 | 原生客户端如何处理 |
| --- | --- |
| API Key | 存入系统钥匙串，作为请求凭据仅发往 `https://api.deepseek.com`。移除本机密钥不会撤销平台上的密钥。不要把密钥贴进提问、源码或 Issue。 |
| 文件与草稿 | 导入、脱敏、编辑和恢复都不会调用模型。普通会话输入框中的文字，包括确认加入的材料，保存在本机 `Application Support/DeepDesk/drafts.json`，**未做应用层加密**。疑似含有 API Key 的草稿暂停保存。未发送草稿不会出现在导出的聊天记录里。 |
| 对话请求 | 发送系统提示、当前问题和本对话中成功完成的历史问答。失败或中断的轮次、最终一步的思考文本不回传。没有自建日志服务或广告 SDK。 |
| 设备时间 | 每次发送或重新生成都会提供设备当前日期和 UTC 偏移。Flash 还按[官方格式](https://api-docs.deepseek.com/zh-cn/guides/latest_reminder/)携带对应轮次的日期、星期、平台和语言，地点留空。识别到询问日期或时间时，额外提供具体时刻和北京时间。应用不请求定位权限。 |
| 联网历史 | Flash 追问会回传已完成轮次的 `server_tool_calls`，含工具步骤中的思考、结果及可用的网页签名，供 DeepSeek 恢复曾读过的网页。**关闭联网后仍会回传这些历史信息**。如需隔离此前的网页内容，请新建对话。Pro 只回传文本问答。 |
| 普通历史 | 在应用的 `Application Support/DeepDesk/conversations.json` 保存提问、发送时间与时区偏移、答复、思考过程、联网步骤、来源、网页签名和用量等，设有文件权限和排除备份标记，**未做应用层加密**。设置中可清除本机对话与草稿。 |
| 导出与复制 | Markdown 导出含标题、问答、模型、异常提示和引用网址，省略思考过程、工具签名与密钥配置。导出文件和剪贴板由用户管理。删除对话不会删除外部副本或服务商已接收的数据。 |

涉及委托人、客户、交易或未公开信息时，先确认材料可交由第三方模型处理。开启联网前，请检查提问和历史中可能被用于检索的敏感信息，不要粘贴含临时访问凭证的链接。脱敏工具不提供合规保证。模型输出仅作工作辅助，请由具备相应资质的人员复核重要结论。

## 开发与验证

```sh
# 单元测试和两个平台的 Release 构建
./Scripts/check.sh

# 仅运行不访问真实 API 的 SwiftPM 测试
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

| 路径 | 职责 |
| --- | --- |
| [App](App) · [DeepDesk.xcodeproj](DeepDesk.xcodeproj) | 应用入口、图标、平台配置与共享方案 |
| [DeepDeskCore](Sources/DeepDeskCore) | API、流式解码、会话状态、钥匙串、文件与脱敏 |
| [DeepDeskUI](Sources/DeepDeskUI) | SwiftUI 工作台、输入框、设置、历史与 Markdown |
| [核心测试](Tests/DeepDeskCoreTests) · [Mac 输入框测试](Tests/DeepDeskViewTests) · [iOS 界面测试](UITests) | 模拟网络、存储、会话状态、键盘事件与 iPhone 交互 |
| [web](web/README.zh-CN.md) | 保留的上游静态网页版，独立运行，与原生客户端不共享数据 |

原生版沿用上游的流式交互和会话分组思路，网络层采用官方 [Chat Completions](https://api-docs.deepseek.com/zh-cn/api/create-chat-completion/) 接口。「智能搜索」声明 `deepseek_web_search` 和 `deepseek_read_url`，「只读链接」只声明后者。网页示例的语音、图片、分支切换和历史 ZIP 导入尚未移植。网页端按上游设计把密钥保存在浏览器 localStorage，请区分两端的存储方式。

贡献前请阅读[开发记录和验证步骤](docs/DEVELOPMENT.md)。欢迎通过 [Issues](https://github.com/okicando/DeepDesk/issues) 提交可复现的问题，示例请使用虚构材料。

## 许可

遵循 [MIT License](LICENSE)。保留 DeepSeek 原始版权声明，应用资源内也包含许可证。项目由社区独立开发，与 DeepSeek 官方无隶属关系。
