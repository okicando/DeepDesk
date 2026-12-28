# DeepDesk 开发记录

## 2026-12-29 · DeepDesk 1.0.0 正式版（9）

- 发布标签 [deepdesk-v1.0.0](https://github.com/okicando/DeepDesk/releases/tag/deepdesk-v1.0.0)。本次从 0.1.7 升级，包含对话版本、历史管理、智能搜索、费用明细、表格和公式排版。功能变化及降级注意事项见[版本日志](../CHANGELOG.md)。
- 从待提交文件导出独立构建目录。Xcode 工程仅更新 Debug 和 Release 的版本号与构建号，保留仓库原有签名配置和共享方案。使用 Xcode 27.3 确认 Mac 双架构（arm64、x86_64）、iOS 模拟器和 iOS 真机目标的 Release 构建均为 1.0.0（9）。
- 167 项核心测试、18 项视图测试和 8 项 iOS 界面测试全部通过。在全新 iPhone 16 Pro Max 模拟器（iOS 27.2）串行验证附件面板、设置和未保存密钥的退出确认、侧栏手势、空回收站、缺少密钥时的草稿恢复、智能搜索开关、临时对话与本机脱敏。
- 本次仅发布源码。Mac 构建使用临时签名，iOS 真机目标未签名，未在实体设备上安装复测，未发起真实付费请求。

## 2026-12-29 · LaTeX 符号与公式显示

- 相对论回答中的场方程包含旧符号表缺少的 `\nu` 与 `\Lambda`。解析器遇到未知命令时会放弃整条公式，导致分式和上下标也显示为源码。现在按命令保留原文和参数，继续解析其余部分，原始内容仍可复制。重新打开历史回答即可使用新排版。
- 原生离线渲染覆盖 755 个无参数命令（含别名和函数名），支持数学字母、重音、带次数的根号、组合数、矩阵、分段函数与多行对齐。行内和表格共用紧凑的 Unicode 表示。保留输入长度、解析步数和嵌套深度限制，不执行自定义宏。
- 回归用例覆盖同一回答内的三条相对论公式、分式和矩阵中的未知命令、未完成的流式内容、普通方括号、金额与代码块。核心和视图测试共 185 项通过。在本机使用 Core Text 检查上述命令的 658 种不同输出，未发现缺字。
- 使用离线样例在 iPhone 16 Pro Max 模拟器打开四条历史回答，核对了[场方程与未知命令](screenshots/math-field.png)、集合和微积分、[矩阵与分段函数](screenshots/math-matrix.png)、行内和表格公式。Mac Release 构建通过，包含 arm64 和 x86_64。本次未在真机复测。

## 2026-12-28 · 真机启动黑屏排查

- 点击桌面图标出现黑屏时，Xcode 仍暂停在上一轮真机调试会话。主线程显示 `SIGKILL`，调用栈从 `dyld4::prepare` 到 `dyld4::RuntimeState::notifyDebuggerLoad`、`lldb_image_notifier`，没有应用或表格代码的栈帧。设备上没有找到相应的终止报告，缺少[终止原因码](https://developer.apple.com/documentation/xcode/sigkill)，具体原因未确定。
- 在 Xcode 继续执行，原调试进程以信号 9 退出。使用同一安装包的新进程已显示历史对话和表格，超过一分钟后仍在运行。未重装或清理数据。若再次发生，先核对调试会话和进程，再脱离调试器从桌面启动，核对首屏及系统终止报告。

## 2026-12-28 · 表格长文本重叠

- 用三列合同清单在 iPhone 模拟器复现。原表格把单元格折成多行后，仍按单行高度排列下一行。Mac 上固定表格宽度为 390 点，表头加三行数据，无论加长一行还是两行，旧布局总高度都为 124 点。
- [回答表格](../Sources/DeepDeskUI/AnswerView.swift)先确定每列宽度，再按实际列宽测量每个单元格，以本行最高的单元格确定下一行起点。短表保留自然宽度，宽表按可视区域限制列宽并支持横向滚动。只改显示，不改历史记录和导出的 Markdown。
- [回归测试](../Tests/DeepDeskViewTests/AnswerTableTests.swift)在同一视图中加长两行中文，再恢复短文本，检查表格高度随内容变化。
- 152 项核心测试、18 项视图测试和 Mac 双架构 Release 构建通过。用虚构历史在 iPhone 16 Pro Max 模拟器分别检查[深色默认字号](screenshots/answer-table.png)和[浅色放大字号](screenshots/answer-table-large.png)。长文本未再重叠，可横滑到最后一列并返回，竖滑可读下一张表，空单元格下方的数值列仍对齐。未做真机验证。

## 2026-12-28 · 本轮费用与缓存明细

- [流式用量](../Sources/DeepDeskCore/DeepSeekClient.swift)新增 `prompt_cache_hit_tokens`、`prompt_cache_miss_tokens`，按[官方接口说明](https://api-docs.deepseek.com/zh-cn/api/create-chat-completion/)解析。已知其中一项时可用总输入量补齐另一项。输入量大于零且缺少两项、统计矛盾、无发送时间或模型未知时不报金额。
- [计费](../Sources/DeepDeskCore/TokenCost.swift)用十进制分别计算缓存命中、未命中和输出，按该轮请求的模型及[北京时间](../Sources/DeepDeskCore/DeepSeekPricingPeriod.swift)选择[高峰或空闲价格](https://api-docs.deepseek.com/zh-cn/quick_start/pricing/)。每个回答版本保留自己的单价。节假日表采用国务院公布的 [2026 年](https://www.beijing.gov.cn/zhengce/zhengcefagui/202511/t20251104_4258873.html)和 [2027 年](https://gaj.wuhan.gov.cn/jmzx/gwyxx/202611/t20261106_2875651.html)放假安排，其他年份按星期与时段估算。单价或放假安排变更后需要更新本地表。
- [费用明细](../Sources/DeepDeskUI/UsageButton.swift)保留发送时间和工具次数，移除设备时区。设置页精简文字。应用仍会将请求和上传内容交给 DeepSeek 处理，云端文件保留策略不变。
- 152 项核心测试、17 项视图测试与 Mac 双架构 Release 构建通过。在 iPhone 16 Pro Max 模拟器用虚构历史核对[回答下方的金额](screenshots/cost.png)、[三项费用明细](screenshots/cost-details.png)、旧记录缺少缓存信息时的显示和[设置文案](screenshots/ios-settings.png)。Flash 空闲时段输入命中 5,120、未命中 7,725、输出 584 个 token，共 0.0101634 CNY。未做真机测试，未调用付费 API 或核对实际扣费。

## 2026-12-28 · 编辑提问与切换回答版本

- [对话界面](../Sources/DeepDeskUI/TranscriptView.swift)的铅笔打开「修改输入」，圆形箭头重新生成该轮回答。有多个版本时，提问下方显示当前序号和左右箭头。切换后定位到对应提问，保留各版原有的追问。
- [会话模型](../Sources/DeepDeskCore/Conversation.swift)沿用 `turns` 保存当前路径，新增可选的 `versionGroups` 保存其他路径和选中序号。新请求只带所选轮次之前的有效问答与本次输入。浏览版本不调用 API，也不改变历史排序。旧记录可直接读取，旧版应用写回历史时可能丢失未选中的版本。
- [编辑状态](../Sources/DeepDeskCore/Workspace.swift)单独管理文字、复用的附件和新上传的附件。取消时只清理本次新上传的文件。编辑重发、重新生成和切换版本都保留普通草稿。临时版本不写入本机历史，退出时尝试清理所有版本的附件。
- 144 项核心测试、16 项视图测试与 Mac 双架构 Release 构建通过。iPhone 16 Pro Max 模拟器中使用虚构租约和离线模拟服务，验证[修改输入](screenshots/edit-message.png)、取消、重新生成、[切换版本](screenshots/answer-versions.png)以及重启后的恢复。未连接付费 API，未做真机验证。
- 首轮带附件的模拟器测试中出现过一次从第 1 版跳回第 2 版。测试副本加入调用记录后未复现。去掉记录再次测试，10 次切换均显示对应问题和回答，包括重启后连续往返 3 轮。最后停留 3 秒仍为选中的第 1 版。首次异常的触发原因尚未确认。恢复项目原始服务后重新构建，侧栏内外手势和无密钥发送后重启恢复草稿的两项测试通过。

## 2026-12-28 · 历史侧栏滑动与批量管理

- [侧栏手势](../Sources/DeepDeskUI/HistoryDrawer.swift)允许从对话行和右侧遮罩左滑收起。移除为旧版行内左滑操作保留的手势排除条件，继续区分水平滑动、上下滚动和长按。
- [历史列表](../Sources/DeepDeskUI/HistoryView.swift)的搜索框右端加入多选按钮。多选期间轻点只切换勾选，底部显示数量和批量操作。搜索条件改变后自动取消选中已隐藏的结果。删除需确认，取消后保留勾选。
- 置顶状态保存在原对话的可选 `pinned` 字段中。置顶分组内按最近更新时间排序，取消后回到原时间分组。旧记录默认未置顶。批量回收只写一次历史文件，保存成功后才停止选中的流式回复和待上传任务。
- 134 项核心测试、16 项视图测试与 Mac 双架构 Release 构建通过。在 iPhone 16 Pro Max 和 iPhone SE 模拟器上用虚构对话验证侧栏交互与批量操作。并行运行时搜索测试未获得键盘焦点，单独重跑通过。

## 2026-12-28 · 长按管理对话与回收站

- [历史列表](../Sources/DeepDeskUI/HistoryView.swift)移除行内左滑按钮。在 iPhone 和 iPad 上轻点打开，长按显示「重命名」和「删除」。Mac 用右键。侧栏标题和遮罩仍可左滑收起。
- [回收站](../Sources/DeepDeskUI/TrashView.swift)位于侧栏底部，最近删除的排在最前。支持恢复、确认后彻底删除或清空，不自动过期。设置里的「清除所有对话与草稿」会一并清空回收站。
- [会话存储](../Sources/DeepDeskCore/Workspace.swift)在原有对话中增加可选的 `deletedAt`。普通记录和回收站共用历史文件，一次写入完成移动。旧记录无需迁移，恢复时保留原 ID 和最后更新时间。旧版本不识别这个标记，降级打开同一份数据可能在普通列表里看到已回收的对话。
- 移入回收站时停止该对话的生成并取消未完成上传，保留已生成内容、可保存的草稿与已确认的附件引用。重启不选中已删除会话。彻底删除或清空才尝试移除对应云端文件，恢复不会延长附件有效期。无法读取草稿时暂停彻底删除，避免遗漏草稿与附件。
- 132 项核心测试、16 项视图测试和 Mac 双架构 Release 构建通过。在 iPhone 16 Pro Max 模拟器上用虚构数据检查[长按菜单](screenshots/history-menu.png)、重命名取消、重启后恢复原回复、[回收站](screenshots/trash.png)单条彻底删除与批量清空的取消和确认，以及空状态和侧栏滑动。批量清空测试删掉了单条测试所需的对照会话，重新载入独立样本后单条测试通过。未在真机上复测，云端附件清理使用模拟服务验证。

## 2026-12-28 · 智能搜索开关

- [输入框开关](../Sources/DeepDeskUI/ModeControls.swift)共用相同的高亮样式和辅助功能状态。移除联网下拉菜单和切换模型弹窗。选用 Pro 时关闭并禁用智能搜索，切回 Flash 后需手动开启。
- 新请求只使用 `.smart` 和 `.off`。开启时同时提供网页搜索与链接读取工具，重新生成也遵循当前开关。保留 `.readLinks` 以读取旧会话并按原始记录展示当时的工具状态。
- 126 项核心测试、16 项视图测试和 iPhone 16 Pro Max 模拟器上的 7 项界面测试通过。验证了两个开关独立操作、Pro 禁用、切换会话与重启后重置。macOS 双架构 Release 构建通过。未在真机上复测，未使用真实 API Key 发起请求。

## 2026-12-28 · 新对话入口与历史侧栏

- 「新对话」移到主工具栏的「更多」左侧。气泡加号用 SwiftUI 路径绘制成模板图像，与系统按钮共用着色。空白首页也保留入口，沿用原有草稿和临时对话确认逻辑。
- 顶部模型菜单只保留 Flash 与 Pro。移除了「API Key 与余额」及分隔线，保留「更多」中的「API Key 与设置」。
- 紧凑布局使用[左侧历史面板](../Sources/DeepDeskUI/HistoryDrawer.swift)。在聊天页右滑打开，在面板标题或右侧遮罩上左滑收起，也可点关闭按钮或遮罩。浏览历史时保留聊天页的滚动位置。iOS 18 及以上通过手势代理避开历史行、可编辑文本和横向滚动区域，iOS 17 使用 SwiftUI 拖动手势。宽屏继续用双栏布局。
- 历史与搜索结果按 `updatedAt` 所在的本地自然日分组。今天单列，前 1–7 天和前 8–30 天分别归组，之后按月显示，往年加年份。跨日或重新进入前台时刷新分组，无需迁移历史文件。
- 在 iPhone 16 Pro Max 和 iPhone SE（第三代）模拟器上检查了[新建按钮](screenshots/iphone.png)和[历史面板](screenshots/history-drawer.png)。使用 9 条虚构会话测试正文搜索、长短会话切换、首屏末条回复、滑动和点击关闭。为行内操作显式指定系统按钮样式后，左滑可见「重命名」和「删除」，取消改名保留原记录。
- 更正滑动方向前，126 项核心测试、16 项视图测试和项目的 7 项 iPhone 界面测试通过，macOS 双架构和未签名 iOS 设备版 Release 构建通过。iPhone SE 模拟器上曾有一次进入长对话后未展开历史，随后两次单独重跑同一流程均通过。
- 更正方向后，在 iPhone 16 Pro Max 模拟器验证右滑打开、左滑收起、搜索、切换会话和单行左滑操作。确认模型菜单仅显示两个模型，切换正常，仍可从「更多」进入设置。未在真机或 iOS 17 上复测。

## 2026-12-20 · 0.1.7 历史会话首屏与应用图标

### 历史会话

- 部分历史会话在 iPhone 上打开后首屏空白，滑动后才显示消息。[TranscriptView](../Sources/DeepDeskUI/TranscriptView.swift) 改用 `VStack` 一次布局消息，并用 `defaultScrollAnchor(.bottom)` 将初始位置设在底部。内容高度增长时，仅在回复仍在生成且用户正在跟随回复时主动滚到底部。
- 带诊断日志的真机版本中，此前空白的会话无需滑动即可显示。用户反馈所测历史会话打开很快，新建对话与滚动流畅。移除临时日志后，真机构建和启动成功，尚未在真机上复测打开历史会话。
- 目前尚未确认空白页的具体根因。极长会话缺少与 `LazyVStack` 在相同条件下的内存和加载耗时对比。

### 应用图标

在仓库根目录运行 `swift Scripts/AppIcon.swift /path/to/icon.png` 导入至少 1024 × 1024 像素的正方形图片。[图标脚本](../Scripts/AppIcon.swift)会保存一份 [1024 像素的原图](../Scripts/AppIconSource.png)。不带参数运行 `swift Scripts/AppIcon.swift` 即可从这份原图重新导出全部资源，避免重复锐化。

- Mac 的 128 像素图标在打包前就已偏软。改用 Accelerate 的高质量重采样，先将图案缩到目标尺寸，再对齐整数像素绘制圆角和阴影。首页和对话中的标志也从原图单独缩放。
- 在 iPhone 和 iPad 模拟器上对比了分尺寸图标与通用图标。分尺寸文件单独查看很清晰，放到主屏幕后反而丢失细节。最终采用 1024 像素的通用不透明图标，导出时轻微增强边缘。见[三端更新前后对比](screenshots/icon-clarity.png)。
- 检查了 Mac 的 10 个图标槽位，解包核对 128 像素图标与预览逐像素一致。在两台临时模拟器上并排安装新旧版本，检查主屏幕图标。重复生成的文件内容一致。未在移动真机上对比图标。

### 发布验证

- 125 项核心测试和 16 项视图测试全部通过。另在独立的 iPhone 17e 模拟器上用移除诊断日志后的代码，按 48 轮、5 轮、48 轮的顺序打开两段本机保存的虚构会话。三次均无需滑动就能看到末条回复。
- macOS 通用版（Apple 芯片与 Intel）、iOS 模拟器和未签名的 iOS 设备版 Release 构建均通过。三个构建的版本均为 `0.1.7`（`8`）。已核对打包后的图标资源及 Mac 本地临时签名。

## 2026-12-20 · 0.1.6 文件解析、会话标题与城市

### 上传与解析

- 参照[构建 Chatbot](https://api-docs.deepseek.com/zh-cn/guides/build_a_chatbot/)继续使用 Chat Completions。原来的本机解析器移到旧会话兼容测试中。正式版不再用 PDFKit 提取文字、按字符截断或把附件拼成「材料」文本。
- [附件面板](../Sources/DeepDeskUI/AttachmentViews.swift)参考 iOS 录屏的加号、横向最近照片和拍照、相册、文件入口。按用户确认上传，允许多选、切换图文或文字解析、重试与移除。文件入口使用系统文件选择器。没有接入微信私有文件列表。相册、相机生成长边最多 4096 像素的 JPEG，避免直接复制原始元数据。其他文件通过原件上传，内容和元数据由用户预先核对。
- [上传客户端](../Sources/DeepDeskCore/DeepSeekFiles.swift)依照[文件解析](https://api-docs.deepseek.com/zh-cn/guides/document_parsing/)发起 `POST /files`。先写 `purpose` 和保留期限，再分块写入文件。文档、扫描件和照片使用 `rich_layout_recognition` 或 `text_recognition`，表格、文本、代码和电子书使用 `user_data`。用安全作用域与文件协调器读取，限制体积，拒绝跨站重定向。识别请求超时覆盖上传和解析，失败不自动重试。
- [发送与队列](../Sources/DeepDeskCore/Workspace.swift)按草稿 ID 隔离，最多三项并行。成功取得回执后，普通草稿只保存引用和文件信息。历史含当轮总计最多 20 份。模型收到的用户消息含文件引用和可选文字，重试不再上传。Pro、过期引用、未完成上传等情况阻止误发。服务端判断实际格式、页数和解析后总量。
- [Files API](https://api-docs.deepseek.com/guides/files_api/)可设置过期时间。普通文件 30 天，临时文件 1 小时。移除、删除对话、清空记录、退出临时对话时尝试删除对应的云端文件。请求断开后服务端仍可能完成解析和计费。云端文件不可下载，请保留原件。旧版对话中的材料文本不会自动再上传。

### 标题和元信息

- 依照[会话标题](https://api-docs.deepseek.com/zh-cn/guides/conversation_title/)，普通 Flash 对话首次提交携带 `title.enabled`，成功后采用流式 `delta.title`。同名加编号，保留生成期间的手动改名。错误、拒答和无标题时保留本机标题，未额外请求标题。
- [可选城市](../Sources/DeepDeskUI/CityLocation.swift)默认关闭。在设置自愿开启后请求系统大致位置和城市级地理编码。定位不阻塞发送，关闭、撤权或进入后台时清空位置，结果最多使用 15 分钟。仅在当前 Flash 提问前的 [latest_reminder](https://api-docs.deepseek.com/zh-cn/guides/latest_reminder/) 中带城市，历史不补写、不回放地点。原始坐标不发往 DeepSeek。

### 验证

- 125 项核心测试和 16 项视图测试通过。覆盖 multipart 字段顺序、原始字节、错误脱敏、文件限制、上传取消与迟到回执、草稿重启、跨会话隔离、密钥变更、过期移除、标题回退和定位授权变化。
- 6 项 iPhone 交互测试均已通过。首轮有一项自动输入断言过早读取了首个字符。改为等待输入框完整值后重跑该项及相关回归，确认缺少密钥时不会丢失输入，重启后恢复完整内容。
- 在独立副本中用示例图片、模拟上传与对话回执验证[最近照片](screenshots/attachments.png)、[确认页](screenshots/upload-confirm.png)、[上传过程](screenshots/uploading.png)、携带文件 ID 发送和[标题显示](screenshots/auto-title.png)。测试用数据和模拟服务未打包进正式应用。
- macOS 双架构与 iOS 模拟器 Release 构建通过，核对了权限用途说明、Mac 沙盒定位权限与本机签名。未连接真实付费接口，未验证真机拍照、iCloud 文件下载、真实定位与服务端文档解析精度。

## 2026-12-20 · 0.1.5 设备时间与搜索记录

0.1.4 的 [Conversation.context](../Sources/DeepDeskCore/Conversation.swift) 仅发送固定系统提示和对话，缺少设备时间。[官方用户元信息标记](https://api-docs.deepseek.com/zh-cn/guides/latest_reminder/)可传日期与星期，不能强制搜索。[官方联网工具](https://api-docs.deepseek.com/zh-cn/guides/web_tools/#chat-completions-api)由模型决定是否调用。服务端为何选中某组搜索词或产生某个错误日期，现有记录无法确定。

### 实现

- [Workspace](../Sources/DeepDeskCore/Workspace.swift) 在密钥与输入校验通过后，每次发送或重新生成只采样一次。[RequestTime](../Sources/DeepDeskCore/RequestTime.swift) 保存时间点和当时的 UTC 偏移，使用公历计算当地日期、星期与北京时间。重新打开历史后保持发送时的当地日期，旧存档缺少时间时不补造。
- Flash 在每条带时间记录的用户消息前放入同轮的 `latest_reminder`，例如 `2026-12-20,星期日,,App,中文`。Pro 使用系统提示提供当前日期与时区。临时会话沿用内存路径。原提问、标题、复制和导出内容不添加这些元信息。
- 每轮提供当前日期和 UTC 偏移。针对常见中英文日期、报时问法，按提问开头 512 个字符判断是否补充精确到秒的本地时间和北京时间。普通请求避免每秒改动系统提示前缀。特殊说法可能无法识别。提示模型优先核对实时授时来源，区分设备时间与在线核验。保留模型原答，不替换、不自动重试。
- 当轮工具状态来自服务端步骤和用量。仅有引用时可能复用了历史，不能据此声称发生了新搜索。仅带引用的结束帧保留先前收到的过程，回传仍须有完整的最终步骤。可手动展开查询词，按有效 URL 去重计算网页数与引用数。发布日期保留来源的日历日期，同一网址冲突或没有可解析的日期时留空。

### 验证

- 95 项核心测试、11 项视图测试和 5 项 iPhone 模拟器界面测试通过。覆盖消息顺序、原始请求体、本地跨日、夏令时切换、非整点时区、重新生成、历史与临时会话、来源日期和无搜索记录等情况。macOS 双架构与 iOS 模拟器 Release 构建通过，Mac 本地签名校验通过。
- 在独立测试副本中将设备时钟固定为 2026-12-20 01:14 UTC+08:00，模拟[智能搜索未返回工具记录](screenshots/time-no-search.png)、[只读链接未读取](screenshots/time-read-links.png)、[搜索词与未引用结果](screenshots/time-search.png)和[网页发布日期](screenshots/time-sources.png)。问答与网页均为测试数据。未用真实密钥发起付费请求，未验证线上模型的检索选择或回答准确性。

## 2026-12-20 · 0.1.4 思考预览与联网

根据 iOS 使用录屏核对生成过程。思考和搜索时自动展开短预览，按出现顺序交替显示模型返回的思考文字、搜索、浏览网页和页内查找。首段正文到达后自动收起，手动展开或收起优先。用时按客户端开始请求到收到首段正文的单调时钟间隔估算，包含网络等待。旧记录不补造耗时。

### 协议与存储

- 沿用 [DeepSeek Chat Completions 的联网工具](https://api-docs.deepseek.com/zh-cn/guides/web_tools/#chat-completions-api)。在 Flash 请求中按选择声明 `deepseek_web_search` 和 `deepseek_read_url`，不强制调用。切换会话、重启或选用 Pro 时关闭新联网。仅在用户确认后切换至 Flash。
- [流式解码](../Sources/DeepDeskCore/DeepSeekStreamDecoder.swift)从 choice 读取 `server_tool_event`，按步骤和步骤内序号配对并发调用。[回复缓冲](../Sources/DeepDeskCore/ReplyBuffer.swift)按 `step_reasoning_done` 划分连续的思考文本，切换阶段立即刷新，文本增量合并刷新。终帧的 `delta.server_tool_calls` 和 `delta.annotations` 提供完整步骤和引用。
- 已成功完成的 Flash 工具步骤与签名保存在对应轮次，后续 Flash 请求可恢复已读网页。未完成的步骤、最终的思考文字和失败轮次不回传。Pro 上下文只带问答。普通历史兼容没有联网字段的旧文件，临时对话仍只留在内存。
- [来源编号](../Sources/DeepDeskCore/WebReferences.swift)按 URL 去重。使用原文 Unicode 码点定位，在 Markdown 解析后添加角标。无法可靠定位时仍可从来源列表查看。站点标识在本机绘制，不自动加载网页或第三方图标。网页签名不显示、不导出。

### 验证

- 83 项核心测试、5 项视图测试和 5 项 iPhone 模拟器界面测试通过。覆盖工具请求与流式事件、引用定位、历史兼容、手动展开、Flash 切换确认和重启后联网关闭等场景。
- 在单独的测试副本中注入模拟响应，验证[实时预览](screenshots/thinking-live.png)、[回答时收起](screenshots/web-reply.png)、[手动展开](screenshots/thinking-expanded.png)和[查看来源](screenshots/web-sources.png)。截图中的企业、财务数据和网页均为虚构。测试副本未打包进应用。
- macOS 与 iOS 模拟器 Release 构建通过，Mac 应用通过本地签名校验。未用真实密钥发起付费请求，未验证真机和线上检索结果。

## 2026-12-20 · 0.1.3 版本号更正

macOS、iPhone 和 iPad 共用的 Debug 与 Release 配置统一设为版本 `0.1.3`、构建号 `4`。保留已有标签 `deepdesk-v0.1.2`。本次仅调整版本信息和文档，应用代码及数据格式保持不变。

## 2026-12-20 · 首页、对话与设置精简

- [Mac 首页](screenshots/mac.png)把输入框和四个模板集中到窗口中央，进入对话后输入框回到底部。[iPhone](screenshots/iphone.png) 和 [iPad](screenshots/ipad.png) 保留底部输入框，大字号下模板改为单列。
- [对话](screenshots/mac-chat.png)只显示 token 总数，点按或用 Mac 指针悬停可查看明细。复制和重新生成保留辅助功能标签，复制后短暂显示绿色勾号。发送快捷键保留在 Mac 按钮提示中。
- [设置](screenshots/settings.png)保留密钥、余额、计费和存储状态。草稿超过 500 个字符时在输入框内显示字数和敏感信息提醒，导入与脱敏仍需预览确认。

基于 `33d6f2e` 验证。67 项核心测试和 1 项 Mac 输入框测试通过，macOS 与 iOS 模拟器 Release 构建通过，Mac 本地临时签名校验通过。预览使用虚构对话和模拟用量，检查了 Mac 小窗口、深色侧栏和 iPhone 辅助功能字号。

在独立副本中使用模拟密钥、独立存储和禁用网络请求的测试服务。iPhone 模拟器通过 [4 项界面测试](../UITests/DeepDeskUITests.swift)，覆盖模板名称、未保存密钥的退出确认、普通草稿恢复和临时对话脱敏。另在副本中注入一轮示例问答，验证用量明细和取消重新生成。未验证真实账户、付费请求或移动真机。

## 2026-12-20 · 普通会话草稿恢复

根据 0.1.1 复测后的需求，普通会话和新对话的输入框现在按会话 ID 保存。临时输入使用独立的内存变量，不进入保存队列。钥匙串沿用原有授权流程，本次没有调整。

- 停止输入 350 毫秒后保存，切换会话、窗口关闭、进入后台和 Mac 正常退出时立即提交未写入的修改。强行结束进程可能丢失最后一次尚未写入的修改。
- `drafts.json` 与 `conversations.json` 分开。两者使用相同的文件权限、原子写入和排除备份标记，均无应用层加密。读取草稿失败时保留原文件并暂停自动保存，不影响读取正常历史。
- 重启仅还原输入框，不自动发送。发送成功入库后移除对应草稿，重新生成保留下一条草稿。删除会话、放弃新对话草稿和清除全部记录会同步清理。旧版退出前仅存在内存的草稿无法从磁盘找回。
- 测试覆盖多会话切换、延迟保存、误贴密钥、首条草稿、重试、删除、临时对话和损坏的草稿文件。另用隔离的 Mac 测试进程连续启动四次，验证输入后立即正常退出、重新打开、在临时对话中退出以及清空后重启。全程使用虚构材料和模拟凭据。

## 2026-12-20 · 0.1.1（2）Mac 手动复测

「关于」窗口显示 0.1.1（2），未显示 Debug 或 Release。下表按手测时看到的现象记录。构建和自动化测试的结果另列。

| 范围 | 观察结果 | 仍需验证 |
| --- | --- | --- |
| 输入 | Enter 发送算术问题并收到正确答案，Shift+Enter 换行。 | 小键盘 Enter、中文输入法选词。 |
| 旧会话 | 公式上下独立的方括号消失。分步方程在灰底块中可读，旁边有复制图标。旧附件会话的标题已能区分内容，原材料和回复仍在。 | 新附件会话的标题。公式复制图标仅确认可见，专业数学排版仍待改进。 |
| 草稿与重启 | 普通会话间切换时各自保留草稿，切回原会话后草稿恢复。正常退出并重启后，消息和回复恢复，模型仍为 Flash，未发送草稿没有恢复。 | 草稿按现有设计仅存在内存中，后续可在退出前提醒。 |
| 钥匙串 | 首次发送时出现两次访问提示。拒绝后提示未获授权，草稿保留。选择「始终允许」后发送成功，重启后新请求成功且未再弹窗。 | 两次提示的触发原因。初始化和发送都会读取钥匙串，需分别记录启动、发送及更换签名后的表现，不能从弹窗次数推断发送次数。 |
| Markdown 与复制 | 标题、两项列表和 text 代码块显示正常，点击复制后显示「已复制」，可粘贴。 | 其他格式未在本轮逐项复测。 |
| 流式回复 | 停止后显示「已停止生成」，可继续发送并获答。切换会话后返回，部分回答和停止状态均保留。 | 本次观察限于会话切换。 |

**较早构建**曾验证 Flash 与 Pro 问答、多轮上下文、会议纪要模板、历史搜索、临时对话界面和 TXT 导入问答。旧构建自动输入后按 Enter 曾只选中文本，当时 ⌘Enter 可以发送。本轮未复现该现象。

**手测范围**还未覆盖 PDF 等其他附件格式、断网和其他请求错误。临时对话的界面表现不能证明设备上的数据已彻底擦除。

### 补充离线回归

在 0.1.1 源码标签之后补了 6 项测试。重新运行 `swift test`，61 项核心测试和 1 项 Mac 输入框测试全部通过。

- [导入](../Tests/DeepDeskCoreTests/ImportedConversationTests.swift)使用虚构的双页文字 PDF、TXT、Markdown 和 CSV，按导入预览确认后的格式拼接草稿。校验新会话标题、重名编号、原文和模拟回复在重载历史后保持一致。未操作系统文件选择器。
- [会话](../Tests/DeepDeskCoreTests/WorkspaceTests.swift)验证不同会话的草稿互不影响、保存历史时不写入草稿。模拟钥匙串拒绝后草稿仍在，未创建请求，恢复授权后手动重发成功。模拟断网后错误保留在历史中，显式重试成功后替换失败记录。未触发真实系统授权弹窗。
- [公式](../Tests/DeepDeskCoreTests/MathTests.swift)验证连续两步方程分别保留独立源码，定界符不生成额外段落。

## 2026-12-20 · 0.1.1 回归修复

根据 Mac 实测反馈修复公式、材料标题和回车发送。以下开发验证使用虚构材料，无需真实 API Key。

| 问题 | 原因与修复 | 复测方式 |
| --- | --- | --- |
| 公式上下出现方括号 | Markdown 先消耗了 LaTeX 转义。先保护公式片段，解析正文后恢复为原生公式或行内字符。对单独成行的方括号，仅在内部有清晰数学特征时处理。 | [公式测试](../Tests/DeepDeskCoreTests/MathTests.swift)覆盖中英文公式、价格、代码、链接、表格和不完整输入。另见 [Mac 排版预览](screenshots/formulas.png)。 |
| 导入后标题都是「【材料】」 | 旧版只取问题第一行。现在提取复核后的正文并识别模板、页号和路径。重名自动加编号，侧栏在中间截断以保留编号。 | [标题测试](../Tests/DeepDeskCoreTests/TitleTests.swift) 与 [会话测试](../Tests/DeepDeskCoreTests/WorkspaceTests.swift)覆盖旧记录、手动改名、重名和重启。 |
| Mac 主回车不发送 | 旧版只绑定了 ⌘Enter。现将硬件回车处理限制在提问框，区分主键、小键盘、修饰键、重复按键与输入法预编辑。 | [Mac 输入框测试](../Tests/DeepDeskViewTests/PromptFieldTests.swift)在离屏 SwiftUI 窗口中投递 AppKit 事件，覆盖发送、选区换行、连续按键、粘贴和模拟中文预编辑。 |

旧档没有手动改名标志。只有标题完全符合旧算法且为已知占位标题时才会修复。加载时在内存中生成标题，下次正常保存时一并写入，不改原始问答。无需重新调用模型或导入文件。

SwiftPM 的 55 项核心测试和 1 项 Mac 输入框测试通过。Mac 键盘测试使用模拟事件，实机输入法候选和第三方键盘映射仍需人工确认。iOS 模拟器未稳定传递外接键盘的回车事件，因此新快捷键仅在 macOS 生效，iPhone 和 iPad 保留原有多行输入方式。

macOS 和 iOS 模拟器的 Release 构建均通过，Mac 本地临时签名校验通过。iPhone 模拟器 3 项界面测试通过，覆盖空密钥、发送后返回草稿、临时对话、模板与本机脱敏。未调用付费 API。

## 2026-12-19 · 建立原生客户端

本版的目标是让日常使用 DeepSeek 的人能使用自己的付费 API 账户，核对调用量并自行保管密钥。首版集中在文字材料的提取、人工复核、问答与导出。客户端不代理请求、不售卖额度，也不提供订阅支付。

### 源码与分支

在本地空 Git 仓库中添加 `upstream`，抓取并快进至 [deepseek-ai/chat-demo v0.1.4 · cdf9617](https://github.com/deepseek-ai/chat-demo/commit/cdf9617c5f265d58e0e1805635b2c10a3d41284d)。用 `gh` 新建公开仓库 `okicando/DeepDesk`，设为 `origin`，默认分支为 `main`。保留上游提交历史和 MIT 声明，原生应用打包根目录 `LICENSE`。

| 提交 | 变更与原因 |
| --- | --- |
| [7e3194d](https://github.com/okicando/DeepDesk/commit/7e3194d) | 把 TypeScript 静态示例放在 `web/`。原 GitHub Pages 工作流保留为 `web/pages.yml.example`，避免推送原生代码时部署网页。 |
| [84dfc20](https://github.com/okicando/DeepDesk/commit/84dfc20) | 加入 SwiftPM 模块和离线测试。移植 SSE 与会话分组逻辑，接入系统钥匙串、PDFKit 和本机历史。 |
| [327a10b](https://github.com/okicando/DeepDesk/commit/327a10b) | 将界面刷新与增量缓存分开，手动停止时保留已接收内容。修复新草稿经历史或临时对话返回时丢失、中文加粗标签显示异常。 |
| [3360e68](https://github.com/okicando/DeepDesk/commit/3360e68) | 加入跨平台 Xcode 工程、SwiftUI 界面、图标、iOS 界面测试及构建脚本。 |

### 实现选择

- **原生移植**。上游使用 TypeScript 和 Anthropic 兼容协议。Swift 版参照 [sse.ts](../web/src/services/api/sse.ts) 的事件分帧方法，处理跨读取边界的 UTF-8、CRLF、注释与多行 data。会话时间线参照 [sessionGroups.ts](../web/src/services/chat/sessionGroups.ts)，按本地日历天分组。可比较 `git diff --stat cdf9617:src HEAD:web/src` 确认上游源码差异。
- **网络**。在 [DeepSeekClient.swift](../Sources/DeepDeskCore/DeepSeekClient.swift) 中固定官方 HTTPS 地址，使用临时 URLSession，拒绝重定向。按[对话接口](https://api-docs.deepseek.com/zh-cn/api/create-chat-completion/)处理 `reasoning_content`、正文、结束原因和用量。收到 `[DONE]` 且有结束原因才完成流。错误信息按状态码映射，避免在界面打印原始响应。密钥验证调用[查询余额](https://api-docs.deepseek.com/zh-cn/api/get-user-balance/)。
- **状态与成本**。单窗口、一次请求，允许生成期间浏览其他普通对话。会话 ID 绑定请求。UI 最多约每 60 毫秒刷新一次正文。成功完成的历史问答进入下一次请求，思考过程与异常轮次不进入上下文。长对话会消耗更多 token，当前不自动截断或总结。重新生成会替换末轮，操作前需要确认。
- **本机数据**。iOS 使用本设备解锁时可用的钥匙串条目，macOS 使用登录钥匙串。普通会话在请求前和完成时原子写入 JSON，文件夹和文件权限分别为 0700 与 0600，读取异常时阻止覆盖。临时对话只存于内存。普通对话未做应用层加密，历史量大时整份 JSON 的读写会增加开销。
- **材料**。仅对用户选择的文件访问安全作用域。PDF 逐页提取文字，无法可靠读取时显示页码，拒绝无提示截断。用户核对草稿后自行发送。脱敏通过本机格式匹配实现，替换表不会写入历史。Markdown 解析只保留 HTTP(S) 链接，远程图片不会自动加载。
- **部署**。Mac 开启沙盒、出站网络和用户选定文件的读写能力。`App/Info.plist` 限制 iPad 多窗口，避免多个窗口同时覆盖同一历史文件。图标源代码见 [AppIcon.swift](../Scripts/AppIcon.swift)。

## 2026-12-20 · 首版验证与交付

调整暗色模式前景与背景的对比度，补充设置页未保存密钥的退出确认。首次验收使用 Xcode 27.3、Swift 6.4.4、macOS 27.3 和 iOS 27.2 模拟器，部署目标为 iOS / iPadOS 17 和 macOS 14。下面的测试不需要真实 API Key。

| 验证 | 结果 |
| --- | --- |
| SwiftPM 单测 | 41 项通过。网络 7、历史与钥匙串 8、导入 5、脱敏 5、Markdown 4、会话状态 12。 |
| XCUITest | 2 项通过。覆盖设置与空密钥状态、临时对话、模板、脱敏预览和应用。 |
| macOS | Debug 启动检查，Release 构建通过，arm64 与 x86_64 通用二进制，本地临时签名校验通过。 |
| iOS / iPadOS | 模拟器 Release 构建通过。检查 iPhone 浅色和 iPad 深色布局，见 [README](../README.md)。 |
| 未验证 | 未进行付费模型调用、实际扣费对账、真机签名分发、旧版系统兼容性实测或 App Store 审核。 |

### 复现步骤

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./Scripts/check.sh
xcrun simctl list devices available
```

在未保存密钥的干净 iPhone 模拟器上执行以下 UI 测试。将设备名替换为本机可用的 iPhone 模拟器名称。

```sh
xcodebuild -project DeepDesk.xcodeproj -scheme DeepDesk \
  -destination 'platform=iOS Simulator,name=iPhone 17e' \
  -derivedDataPath build/uitest -parallel-testing-enabled NO test
```

`swift test` 使用模拟 URLProtocol、可控事件流、内存密钥和独立临时目录。真实服务联调应单独记录所选模型、成功或错误状态、用量是否返回，使用虚构材料，禁止提交凭据、账单截图或客户原文。

### 版本迭代

新克隆默认只有 `origin`。需要对照上游时可运行以下命令。

```sh
git remote add upstream https://github.com/deepseek-ai/chat-demo.git
git fetch upstream
git log --oneline cdf9617..upstream/main
git switch -c codex/next-feature
```

已有 `upstream` 时从 `git fetch` 开始。上游源码已移动，合入前先对照目录和协议差异。迭代时同步 Xcode 的版本号、[CHANGELOG](../CHANGELOG.md) 和验收结果。原生标签采用 `deepdesk-vX.Y.Z`，与上游 `v0.1.x` 标签分开。

下一步优先评估历史数据库迁移与加密、消耗预算提示、长对话上下文选择，以及离线 OCR。以上为后续候选项。
