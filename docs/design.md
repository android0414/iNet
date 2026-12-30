# iNet 抓包助手设计方案（v0.3.56）

## 1. 产品定位

iNet 是面向 macOS 开发者的本地网络调试代理。用户可以在同一原生窗口里完成流量抓取、HTTPS 解密、应用与域名归类、请求与响应检查、重复请求、映射联调和插件分析。

v0.3.56 修复 Mock / Map Local 响应在抓包记录里被截断导致 JSON 解析失败：此前 Mock 与 Map Local 的本地响应也按「正文预览上限」（默认 512 KB）裁剪，超过上限的 JSON 会被从中间截断，界面因此无法按 JSON 展示/格式化并误报格式错误（而客户端实际收到的是完整响应）。现在本地响应本身已在内存中，抓包记录不再按 captureBodyLimit 截断，改用较大的安全上限 max(captureBodyLimit, maxRequestBodyBytes)；上游流式响应被截断时，Body 页签与 TreeView 也会明确提示「正文预览已截断」，避免误判为格式错误。新增「大 Mock 响应抓包完整保留」集成测试，共 153 项。v0.3.56 修复断点暂停过久导致的 502 与重复断点：客户端（手机）在断点暂停期间超时会主动断开连接，此前恢复后代理仍向已断开的客户端连接写响应，触发 Broken pipe 并被记成 502。现在断点等待循环每 200ms 用非消耗 poll/peek 检查客户端连接，一旦断开立即撤回等待项并返回 clientDisconnected，不再向死连接写 502；响应断点保留服务器真实状态码与用户修改后的响应内容作为记录并注明未送达，请求断点则记录请求未发往上游。同时手机超时重试不会再堆积重复的断点等待项，解决「断点停久了会触发多次断点」的问题。新增客户端断开（请求/响应断点）两项集成测试，共 152 项。v0.3.56 修复断点暂停后恢复请求出现 502「send 失败: Broken pipe (32)」：上游 keep-alive 连接在断点暂停期间（如 35 秒）被服务端空闲关闭后，代理仍复用了这条失效连接写入。现在复用前先做一次不消耗数据的 poll 存活探测（对端已关闭 / 连接异常 / 有未预期数据都视为不可复用），直接改用新连接；若探测后仍发生竞态（写入 EPIPE/ECONNRESET，或写入成功但读响应头前就 EOF/reset 且未收到任何响应字节、未转发 1xx 临时响应），自动重连并重发一次作为连接级恢复（RFC 7230 6.3.1），不再把「上游重试次数」默认 0 与连接复用失效恢复混为一谈。新增断点 keep-alive 超时重连集成测试，共 150 项。v0.3.56 修复「form/body 参数改完不生效」并保证改动真正送达服务器：修复请求断点编辑后响应阶段仍显示旧请求体的问题（响应断点与本地响应分支改为读取编辑后的请求体，并单独跟踪展示用请求体避免 chunked 分块帧外泄）；新增不二次编码的 URL 解析器 ComposeRequestCodec.parseAbsoluteURL，修复 URL 中同时存在已编码参数（如 `%7B%22...%7D`）与未编码字符（`|`、空格、中文等）时 Foundation `URL(string:)` / `URLComponents(string:)` 把 `%7B` 变成 `%257B` 导致参数损坏的问题，统一用于目标解析、重放请求、脱敏与 URL 显示；Query/Form 参数写回时对 `&`、`=`、空格、非 ASCII 与孤立 `%` 做百分号编码、已编码参数原样保留，编辑后的值不再破坏整个参数表；HAR 导出、CaptureFlow 查询参数解析与 MCP 预览 URL 改用同一解析器；请求断点修改检测改为与编辑前显示体比较并把编辑结果同步到展示与转发；断点窗口被关闭或断点工具被禁用时自动按 Abort 废弃所有等待中的断点请求（客户端立刻收到 502 结束 loading、代理线程不再阻塞），已处理记录显示实际生效的编辑结果；设置页新增「上游连接重试」配置（默认 0 次，不重试）。修复 JSON 视图折叠失效：修复 JSON 视图（含 Map Local 与 Request/Response Body）折叠失效——渲染层改为与“可见行目标文本（含折叠摘要）”比较，折叠时才会真正改写为可见行投影；断点窗口 multipart/form-data 请求隐藏 Form 页签（无法映射为键值表，应在 Body 修改参数），响应与请求 JSON Body 改用与 Map Local 一致的可折叠 JSON 代码视图并默认展开；断点编辑器显示的 JSON 会自动格式化，但未编辑时仍原样转发原始字节；JSON 格式化改为保留字段原始书写顺序与字符串原样内容（不再按字母重排导致自定义字段位置被改动）；移除输入时对整篇文档做全角标点替换的兜底（它会把 JSON 字符串里的中文引号改成 ASCII 引号、清空全部语法着色导致前面行变灰，并引发误报行号），全角标点仅在键入单个字符时转换（粘贴的多字符内容原样保留，不修改 JSON 字符串里的中文引号）；文本存储丢失语法着色时自动整段重刷，避免局部刷新留下灰行；修复 JSON 编辑时输入的内容被重复写入导致多出一行一个字符的问题（实时输入期间 AppKit 视图为唯一数据源，模型未同步时不再按旧偏移量增量替换；视图文本与上次渲染不一致时改为整段重写）；格式化改为直接读取编辑区当前实时文本（含提交输入法组合输入），再写回格式化结果；移除 Request 的 TreeView 页签（保留 Response TreeView）；修复只读 Body/Raw 文本视图被子类强转失败导致内容空白的问题（NSScrollView 直接承载 InspectorSelectableTextView）；只读 Body/Raw 聚焦时显示光标；修复 JSON 格式化不生效（渲染层按文本差异判断是否重写字符内容）；JSON 编辑回车自动缩进到子元素层级并在空容器中展开成块；新增 4 项自动缩进单测，共 142 项。v0.3.55 修复 JSON 编辑体验：Request/Response Body 与 Map Local/撰写/断点编辑器支持编辑卡顿治理（小文档同步解析、大文档后台分析，输入防抖并按变更行增量更新，不再每次按键全量重建文本与高亮）；中文输入法全角标点自动转为 ASCII 符号（全角引号、冒号、逗号、括号等）；新增 JSON 符号自动成对（输入 { [ " 自动补全闭合、选中内容包裹、已存在闭合符时跳过、空对一起退格删除，字符串内引号不重复补全）；Map Local 响应编辑器始终显示「格式化」并支持自动格式化开关，JSON 错误实时提示行列位置；Request/Response/撰写/断点 Body 获得焦点后可直接 Cmd/Ctrl+A 全选并支持全选复制；新增 5 项自动成对与 JSON 校验/全角规范化单测，共 138 项。v0.3.54 修复左侧固定区与请求 Body 的自动折叠问题：固定区同步折叠状态时改为「只对首次出现的路径默认折叠」（PinnedCollapsePolicy.defaultCollapsedKeys 记录已见路径），抓包过程中新接口不断出现时不再把已展开、正在查看的路径重新折叠；修复 v0.3.53 引入的后台解析回归——defaultCollapsedStarts(minimumLevel: 0) 不应折叠任何容器（现在 0 表示全部展开），Response/Request Body 与 Map Local JSON 编辑器默认恢复为完全展开，折叠仍可手动触发。新增 2 项单测（固定区折叠策略、JSON 0 级默认展开）。v0.3.53 修复媒体正文与长时抓包卡顿并增强端口配置：HTTPBodyClassifier 按 Content-Type 识别视频/音频/图片/字体/二进制，Body 与 TreeView 不再对媒体正文做文本或 JSON 解析，仅展示十六进制摘要；PayloadPresentationCache 增加 isBinary/mediaKind，同一正文缓存 24 项；JSON 代码视图的行号/折叠/路径分析改到后台线程，大文档搜索异步执行，加载时显示「正在解析 JSON…」；FlowStore 为全局统计、应用分组、域名/路径计数、固定树 endpoint 计数与域名树节点引入增量索引，新增流量仅更新 1–2 个条目；筛选结果支持单条增量插入/更新（默认 ID 排序时 O(1) 追加）；新增正文内存预算（默认 64 MB），超出后从最旧记录收缩正文预览到 32 KB；CaptureFlowSnapshotStore 支持增量 upsert/remove，MCP 快照不再每条请求整表拷贝；客户端进程识别结果缓存 15 秒，减少高频 lsof 子进程开销；HTTPS 上游握手失败（SecureTransport 偶发 -50）重试从 3 次提升到 5 次；新增「工具 → 更改代理端口…」窗口（ProxyPortView），支持抓包运行中热切换端口并在端口占用时回滚。v0.3.52 修复顶部工具栏「清理全部流量」按钮在有流量时仍不可点击的问题（RootView 未观察 FlowStore，按钮状态停留在启动时的空状态；现在由 AppModel 发布流量条数镜像驱动工具栏状态），并针对大数据量抓包做性能优化：FlowStore 为筛选结果、全局统计、应用/域名分组、侧栏域名树、搜索文本加入版本化缓存，upsert 稳态淘汰改为单次线性扫描（5000 条时约 26.8 ms → 1.4 ms/条），搜索改为 UTF-8 字节扫描（每次输入约 33 ms → 10 ms），请求行时间格式化改用共享 DateFormatter（5000 行约 157 ms → 个位数毫秒），固定/域名树重建由 31.8 ms 降到 3.9 ms，侧栏固定树与代表请求查询加入缓存，固定判断改用 Set 索引。v0.3.51 修复系统「始终显示滚动条」时滚动条仍常驻的问题：overlay 样式下 AppKit 不会自动隐藏滚动条，改为手动控制——滚动时显示、停止滚动约 0.7 秒后隐藏（bounding 变化通知 + 实时滚动通知），并对之后新建/重建的滚动条同样生效；滚动条宽度保持 9pt。v0.3.50 统一滚动条为随滚动显示的细样式：无论系统「显示滚动条」偏好如何，强制所有 NSScrollView / SwiftUI ScrollView 使用 overlay 样式（不滚动时不显示），并把滚动条宽度从系统默认 17pt 收窄到 9pt，内容区宽度不受挤压；新增 ScrollBarStyler 并在应用启动时安装。v0.3.49 收敛导入入口并调整工具栏、加入 LICENSE 与作者信息、新增 releases 历史版本归档：移除窗口右上角工具栏的导入图标与请求菜单中的「导入 HAR…」，导入仅保留在文件菜单（⌘⇧I）；清理按钮成为工具栏最左图标，并在圆角边框内增加左侧留白；新增 MIT LICENSE（作者王文旭 / 中国 / wwx2mail@163.com）与中英日韩德法六语言 README，应用「关于」页与 Info.plist 同步作者版权信息；新增 releases/<版本号>/ 归档目录与 releases/README.md，package-dmg.sh 打包后自动归档；同步更新设计图与 DMG 安装包。原 v0.3.49 收敛导入入口并调整工具栏：移除窗口右上角工具栏的导入图标与请求菜单中的「导入 HAR…」，导入仅保留在文件菜单（⌘⇧I）；清理按钮成为工具栏最左图标，并在圆角边框内增加左侧留白以保持左右对称；同步更新设计图与 DMG 安装包。v0.3.48 将全部示例请求参数与返回结构改为通用假数据：接口路径改为 /v1/items、/v1/account、/v1/notifications/count，参数改为 view_style、loadMode、pagingParams、source、hasMore、actionType、itemId、entry_type 等通用字段，响应体改为商品/列表/账户/通知类示例，Mock 接口、组合场景、断点规则、映射规则、Guide 文案、文档示例与 120 项测试代码同步替换，重新生成全部 35 张设计图与 DMG 安装包。v0.3.47 清理仓库与设计图中的所有业务隐私引用：演示数据、界面占位文案、MCP 指南、文档示例与测试样例中的业务域名、接口路径、请求头、客户端名、用户标识、内部 IP 与 UA 全部替换为 api.example.com、/v1/items、DemoApp 等中性示例；重新生成全部 35 张设计图与 DMG 安装包，开源代码与截图不再包含任何具体业务流量信息。v0.3.46 将「导入 HAR」与「清理全部流量」入口统一收敛到窗口右上角工具栏：中间请求列表头部移除导入与垃圾桶按钮，顶部工具栏新增导入与清理图标；文件菜单新增「导入 HAR…」（⌘⇧I）并把「清空流量」统一更名为「清理全部流量」（⇧⌘⌫），请求菜单新增「导入 HAR…」与「清理全部流量」，工具菜单移除重复的导入项；同步更新设计图与 DMG 安装包。v0.3.45 清理全部第三方产品名称引用：README、说明文档、使用说明、设计文档、架构文档、界面提示与示例数据中不再出现第三方工具名，改用通用功能描述（如«可拖拽工作台»«常见 HAR 格式兼容»），并同步更新设计图与 DMG 安装包。v0.3.44 增加 DMG 安装包与完整交付文档：新增 scripts/package-dmg.sh（hdiutil 构建可写镜像、Applications 快捷方式、文档目录、Finder 图标视图布局、UDZO 压缩与 hdiutil verify），新增 scripts/generate-design-shots.sh 统一重新生成 docs/design 下全部 35 张设计图；新增 docs/使用说明.md（操作手册）、docs/说明文档.md（产品与功能规格）、docs/架构文档.md（架构与模块设计）；Makefile 增加 dmg 与 design-shots 目标；README 重写为 GitHub 开源风格的中英文双语说明（README.md / README.en.md），包含项目简介、界面预览、完整功能特性、安装与快速开始、文档索引、技术栈、当前边界与贡献指南。v0.3.43 支持 HAR 导入并关联 .har 文件：新增 HARImporter 解析 HAR 1.2（兼容 iNet 导出的 _packetLens 元数据及 Chrome/Safari/常见工具导出的通用 HAR），还原为完整 CaptureFlow（URL/方法/状态/Header/Query/正文/耗时/映射/插件标注）；工具菜单新增「导入 HAR…」（⌘⇧I）、请求列表工具栏新增导入按钮；Info.plist 声明 com.packetlens.har 文档类型并在启动时向 LaunchServices 注册，Finder 双击或「打开方式」可选择 iNet 打开 .har 文件，应用已运行时直接导入。HAR 导出同时补充 clientApp/remoteAddress/note/isFavorite 元数据便于往返。v0.3.42 把插件中心内的两块长指南移出主弹窗：修复「MCP 使用说明与示例」与「扩展插件：内置与外置」此前直接展开在插件中心内、导致弹窗过长需要大量滚动的问题。现在两处都改为折叠条（仅一行标题 + 摘要 + 打开指南），点击后分别在标准二级窗口 MCP 指南（860×680）与扩展插件指南（860×640）中展示完整示例与复制/安装按钮；底部「MCP 指南」按钮与文档菜单也改为打开对应窗口。v0.3.41 完善内置 MCP 使用说明与插件扩展能力：插件中心新增「MCP 使用说明与示例」区块（智能体接入、抓包数据开放、Mock 三类用法，可一键复制完整指南）与「扩展插件：内置与外置」指南（外置 plugin.json + stdin/stdout 协议示例与内置 Swift 插件示例）；「已安装插件」右侧新增「添加插件」菜单，支持从文件夹安装插件、安装示例插件 json-audit、新建插件模板 my-plugin 和打开插件目录；底部新增「MCP 指南」与文档菜单入口；docs/mcp-mock.md 增加 4 个完整示例，docs/plugin-sdk.md 增加应用内安装入口与 3 个外置/内置插件示例，打包时把 docs/mcp-mock.md 与 docs/plugin-sdk.md 一并放进 App Resources。v0.3.40 修复有请求时中间栏被撑宽、挤压右侧详情的问题：SwiftUI 在请求列表出现内容后会重新分配 HSplitView 宽度，中间栏被撑到 640pt、右侧只剩 420pt 最小宽度；同时 SplitViewDefaultRatio 曾把这次自动重排误判为用户拖动而锁定了错误比例。现在只有真实鼠标按下（拖动分隔条）时才记录用户比例，其余情况（首次布局、内容变化重排、窗口缩放）都按默认比例恢复，三栏稳定保持 21.6% / 25.7% / 52.7%，中间列表与摘要 53% / 47%，Request 与 Response 31.7% / 68.3%。v0.3.39 为请求列表与侧栏路径增加批量操作：列表支持 ⌘ 点击切换、Shift 点击连选、⌘A 全选当前筛选结果、⌘⌫ 或多选时按 ⌫ 批量删除、Esc 退出多选，选中多行时标题显示「已选 N」并提供「取消多选」；多选状态下右键菜单只保留「导出所选为 HAR」和「删除所选请求」；左侧栏的域名 / 固定 URL / 路径节点右键菜单新增「导出该路径下请求为 HAR…」与「删除该路径下的全部请求」，删除当前正在查看的路径后自动清除筛选回到全部列表。v0.3.38 将 Response 检查器的默认页签从 Header 改为 Body：选中请求后右侧默认展示响应正文（JSON 自动格式化并保留搜索、折叠与 JSONPath），Header / Raw / TreeView / Summary 仍可手动切换。v0.3.37 调整各分区默认比例：SwiftUI HSplitView / VSplitView 不会按 idealWidth 分配初始宽度，新增 SplitViewDefaultRatio，在首次布局后通过 AppKit NSSplitView.setPosition 按比例设置分隔条，三栏默认 21.6% / 25.7% / 52.7%，中间列表与选中请求摘要 53% / 47%，Request 与 Response 31.7% / 68.3%，与目标布局比例一致；窗口缩放时按当前比例等比例变化，用户手动拖动分隔条后会记住拖出的比例，不再被默认比例覆盖。v0.3.36 将默认外观改为「黑色风格」：首次启动即进入深色工作台，不再跟随 macOS 浅色外观；仍可在设置页或工具栏切换为「跟随系统」，选择继续持久保存。v0.3.35 精简请求列表行内容：移除路径列末尾的插件标注数量徽标和本地映射/远程映射/Mock 响应徽标，这两类信息在右侧检查器的插件页签、Summary 与详情头部保留，列表只保留置顶、收藏、备注三个轻量标记，减少干扰。v0.3.34 修复中间栏拖窄后请求列表顶部出现大片空白的问题：当中间栏宽度小于列表最小内容宽度、列表进入横向滚动模式时，双轴 ScrollView 会把高度小于可视区的列表内容垂直居中，导致表头上方空出一段。现在为横向滚动模式下的列表内容补上最小可视高度并按顶部对齐，表头始终紧贴搜索栏下方。v0.3.33 修复请求列表不会自动跟随最新请求的问题并合并详情头部：FlowStore 新增手动选择状态记录，用户没有手动选中某条请求时，只要有新请求进入筛选结果就自动选中最新的那条（按 sequence 判断，与列排序无关）；用户手动点选列表行（包括点击当前自动选中的那一行）后锁定选择，新请求不再覆盖；清空流量、筛选把当前选中项排除、或选中项被容量淘汰/删除时，自动回退为跟随筛选结果里最新的请求，避免出现详情区停留在旧请求或空状态。同时把右侧检查器顶部原有的方法/状态/协议、主机、URL、操作按钮（重复、备注、收藏、固定、复制）、耗时等 meta chips 与备注整体合并进中间栏底部的「选中请求摘要」面板，右侧检查器现在直接从 Request / Response 页签开始展示，纵向空间更多留给 Header/Query/Body。v0.3.32 修复拖窄中间栏时请求列表被裁切的问题：列表始终保留完整列集（状态点、ID、路径、客户端、方法、状态、响应、时间、持续时间、Request、Response），路径列吃掉剩余宽度（最小 200pt）；当中间栏宽度小于内容宽度时启用横向滚动，列表内容按 contentWidth 布局且列头随纵向滚动固定在顶部，不再出现列被硬裁切或错位。v0.3.31 优化请求列表列宽分配：新增 FlowColumnLayout，按中间栏可用宽度自适应显示列（宽度阈值 620/700/820/900/980/1060），宽度不足时依次收起 响应码、客户端、持续时间、Request、Response 等列，路径列获得宽度减固定列后的剩余空间（120–480pt 区间），解决此前窄窗口下路径被挤成「/2...」的问题。v0.3.30 完善表单与 multipart 正文的可读性：Body 页签对 multipart/form-data 按标准分界线格式展示（`--boundary` 分隔分区、保留分区 Header、文本正文与文件摘要）；Form 页签同时解析 urlencoded 与 multipart 字段；TreeView 页签对 urlencoded/multipart 改为键值表显示，键列宽度按最长字段名自适应（避免长字段被截断）。v0.3.29 把请求列表列顺序改为 状态点、ID、路径、客户端、方法、状态、响应、时间、持续时间、Request、Response；点击任意列头可按该列升序/降序排序并显示排序箭头（默认 ID 降序）；路径列只展示 path，不再带域名与查询参数；新增客户端 IP 字段并在代理层写入；顶部内容类型筛选条增加协议/内容类型分组分隔线；Request/Response 详情页签分为主区与次区（Request：Header/Query/Body/Form/Raw | TreeView/Summary/Comment，Response：Header/Body/Raw | TreeView/Summary），新增 Form 与 Comment 页签；侧栏固定区的固定 URL 作为独立条目展示为 host/path，可展开查看子路径且子路径默认折叠，固定 URL 下的子路径也会纳入固定层级。v0.3.28 修复左侧切换筛选后需要手动点击请求才显示详情的问题：FlowStore 的域名/IP、URL 路径、应用、抓包类型、内容类型与搜索筛选条件变化时，若当前选中请求不在新结果中，会自动选中结果里的第一条并同步刷新 Request / Response 检查器；结果为空时清空选中。v0.3.27 把所有二级弹窗从 SwiftUI sheet 改为标准 macOS 独立窗口（NSWindow，标题栏含系统关闭/最小化/缩放按钮）：插件中心、HTTPS 根证书、本地/远程映射管理器与编辑器、网络条件管理器与编辑器、断点规则管理器与编辑器、备注编辑器、编辑并重复统一由 PanelWindowController 承载，支持自由缩放与窗口位置记忆；窗口内不再绘制自绘关闭按钮，关闭/取消/完成等操作通过 PanelDismiss 关闭窗口，主窗口关闭时一并关闭所有二级窗口。v0.3.26 去除点击后残留的焦点框：主窗口、设置窗口、断点独立窗口和各二级 sheet 根视图统一添加 `.focusEffectDisabled()`，屏蔽系统键盘导航（全键盘控制）在按钮点击后绘制的蓝色焦点框；内容筛选胶囊、侧栏、列表、工具栏与各弹窗按钮均不再出现残框。v0.3.25 改进 Map Local 的 JSON 编辑器：编辑态改用 AppKit NSTextView 承载，支持跨行自由选择与块操作（整块删除、剪切、复制、粘贴、连续输入，删除整行后可继续删除），编辑后只按差异刷新变化行的语法/搜索高亮并保留光标与选区；折叠状态下开始编辑会先自动展开折叠再继续编辑。v0.3.24 为所有二级窗口统一增加左上角关闭按钮：新增共用组件 SheetCloseButton（圆形底 + xmark），接入插件中心、HTTPS 证书、本地/远程映射管理器与编辑器、断点规则管理器与编辑器、网络条件管理器与编辑器、备注编辑器、编辑并重复、断点窗口；原先位于右上角的 xmark 关闭按钮统一移到左上角，网络条件编辑器补充标题栏。v0.3.23 修复 JSON 代码视图的三处体验问题：行号区在滚动与折叠时出现数字错位重叠，现改为滚动后整体重绘标尺；缩进标线与行号区分隔线越界覆盖到上方搜索栏，现裁剪到标尺自身 bounds 内；来回折叠展开卡顿，现改为按差异行增量替换文本存储并缓存已高亮的行，12,505 行样例的单次折叠约 4ms、展开约 44ms（原先整段替换约 1.2s）。v0.3.22 修复「黑色风格」切回「跟随系统」后界面停留在暗色的问题：macOS SwiftUI 在 preferredColorScheme 从 .dark 变回 nil 时不会把环境的 colorScheme 还原为 light，会出现窗口外观已是 Aqua、界面却仍按暗色渲染的“卡住”现象。现在改为显式解析系统明暗并始终传入 .light 或 .dark，同时监听系统主题变化与切回前台刷新系统明暗。v0.3.21 调淡 JSON 代码视图的缩进对齐标线：深色主题改为 4.5% 白、浅色主题改为 5.5% 黑，标线更贴近正文背景，长时间阅读不再抢眼；同时覆盖只读 Body 视图与可编辑的 Map Local JSON 视图。v0.3.20 JSON 代码视图默认全部展开：Request/Response Body 与 Map Local 的 JSON 编辑器不再默认折叠第 3 层及更深层级，折叠仍可手动触发；只读 Body 复制包含折叠行的选区时，会把折叠节点展开为完整源内容，不再复制带省略号的摘要预览；修复正文高度变化后横向约束导致左侧文字被行号区遮挡的问题。v0.3.19 移除侧栏顶部的品牌区块（应用图标、iNet 标题、macOS 抓包助手副标题与根证书状态图标），侧栏直接从「固定」分组开始，释放纵向空间；根证书信任状态仍可在顶部工具栏、证书管理页和设置页查看。v0.3.18 改进 JSON 正文查看体验：Request/Response Body 的只读 JSON 视图改用 AppKit `NSTextView` 承载，支持跨行自由选择、框选与 `⌘C` 复制；视图底部新增路径栏，实时显示鼠标悬停字段的 JSONPath（如 `$.data.items[0].id`），悬停离开后恢复提示文案；折叠、搜索高亮与跳转保持原有行为。v0.3.17 流量列表路径列改为尾部省略（ellipsis 放在结尾而不是中间），并再次收紧 ID / 方法 / 状态 / 大小 / 耗时 / 远端 IP 列宽与列间距，让 URL 路径尽可能多显示。v0.3.16 品牌更名与图标更新：应用显示名称从 PacketLens 调整为 iNet，应用图标和界面品牌标识改为白底橘黄色艺术字 `iNet`（右下角带 `>_` 提示符，参考图比例），`.app` 包输出为 `dist/iNet.app`；证书名称（PacketLens Root CA）、请求头与配置目录保持不变以兼容已安装的根证书与本地数据。v0.3.15 调整流量列表列布局：状态码列压缩紧凑，远端 IP 移到最右侧（大小、耗时之后），路径列优先占用剩余宽度，优先展示完整 URL 路径；同步更新设计图。v0.3.14 修复「编辑并重复」发送明文 HTTP 请求时报 “The resource could not be loaded because the App Transport Security policy requires the use of a secure connection” 的问题：在 Info.plist 中开启 `NSAppTransportSecurity` 的 `NSAllowsArbitraryLoads`，使代理工具可以重放任意 `http://` 请求。v0.3.13 完善撰写与断点的联动提示：编辑并重复发出的请求经过本地代理时若命中断点规则，编辑器底部会提示规则名称、发送期间显示「请求已暂停在断点窗口」，请求等待时间延长到 120 秒；命中 Map Local 或 Mock 时 Response 标题栏标注响应来源；补充 URLSession 经过本地代理转发时保留请求头、Query 与 Body 的集成测试。v0.3.12 修复断点相关问题：断点窗口改为独立 AppKit 窗口，不再与主窗口 sheet（例如仍然打开的断点规则管理器）冲突，命中断点后手机请求暂停时窗口会自动置前显示；Response 断点现在同样覆盖 Mock 与 Map Local 产生的本地响应，不再被直接跳过；全部断点处理完成后断点窗口会自动关闭；Continue 调整为主操作按钮，Execute 改为次要按钮以避免误触。v0.3.11 在 v0.3.10 基础上把「编辑并重复」升级为 撰写界面，并新增断点调试：撰写窗口顶部为方法与 URL，左侧 Request 支持 Header / Query / Body / Form / Raw 五个页签，Header、Query、Form 为可编辑键值表，Query 与 URL、Form 与表单 Body 双向同步，Raw 支持整段 HTTP 编辑与校验；右侧 Response 在发送后展示状态、Header、Body、Raw，并提供模板菜单与发送 ⌘↩。断点支持工具菜单和 URL 右键规则入口、Request / Response 阶段开关、命中断点后的悬浮断点窗口与 Continue / Abort / Execute 动作。v0.3.10 在 v0.3.9 基础上为本地映射与远程映射编辑器增加标题栏保存按钮，按钮内以等宽徽标标注 ⌘S，同时保留底部保存按钮和原有 ⌘S 快捷保存。v0.3.9 在 v0.3.8 基础上修复弹窗下沉问题：大尺寸弹窗按当前屏幕和宿主窗口可用高度自适应，避免超出可用区域；同时监听 AppKit sheet 开始与结束通知，在嵌套弹窗关闭后恢复父窗口与祖先窗口原始位置，保持弹窗操作前后位置稳定。v0.3.8 在 v0.3.7 基础上为设置页「HTTPS 证书安装页」增加二维码：局域网监听且检测到局域网 IPv4 地址时，直接按当前证书安装 URL 生成二维码，手机扫码即可打开安装页下载 iOS 描述文件或 Android CA；仅本机监听或未检测到局域网 IP 时显示不可扫码提示。v0.3.7 在 v0.3.6 基础上扩展 MCP 能力，将当前抓包会话通过线程安全快照开放给智能体：新增 capture_search、capture_stats、capture_get、capture_export 工具，支持按域名/IP、路径、方法、状态、时间、Header、Query、正文、大小和耗时筛选；capture_export 每条记录生成 request.txt 与 response.txt，单条使用序号_日期目录，多条自动按接口路径分组；导出文件注册为 MCP Resources，支持 resources/list、resources/read 和 Embedded Resources。v0.3.6 在 v0.3.5 基础上为左侧栏增加域名/IP 筛选框：支持按域名、IPv4/IPv6、端口和完整 URL 实时筛选固定项与域名分组，筛选时展示匹配的折叠路径树，支持选中、展开、右键菜单和清除筛选。v0.3.5 在 v0.3.4 基础上完善流量列表的复制 cURL 命令：命令使用 shell 续行符分行，依次输出 URL、`-X` 方法、Host/Connection/业务请求头、`--data-raw` 文本请求体和 `--proxy http://localhost:端口`，完整保留 POST 表单参数。v0.3.4 在 v0.3.3 基础上为 Map Local 响应和 Request/Response Body 增加类 IDE 的 JSON 代码视图：左侧折叠箭头与行号固定分栏，默认折叠第 3 层及更深层级，折叠节点显示灰底单行摘要，点击折叠箭头或摘要行均可展开，展开后仅箭头触发折叠；支持行内编辑、JSON 格式化、字段/值/行内容搜索、大小写不敏感高亮、匹配计数、回车和上下按钮跳转，并自动展开匹配行所在层级。v0.3.3 在 v0.3.2 局域网与证书门户基础上补充固定 URL 树、结构化检查器、可拖拽工作台与 MCP Mock：固定 IP/URL 可在侧栏折叠浏览，Query 与 Body 支持筛选，Request/Response 支持格式化 Body、TreeView 与 Summary；三栏、中间请求列表/选中摘要、Request/Response 均支持拖拽调整大小，顶部工具栏改为紧凑图标并新增「跟随系统 / 黑色风格」外观切换。内置 `MCP Mock Server` 插件在 `127.0.0.1:9100/mcp` 提供 Streamable HTTP MCP 服务，智能体可配置接口规则、参数路由、多 case 选择策略和组合场景。应用图标更新为白底蓝字艺术字品牌标识。原 v0.3.2 在 v0.3.1 局域网监听基础上补充内置证书安装门户，手机配置代理后访问 `http://Mac局域网IP:端口/ssl` 即可安装 PacketLens Root CA。代理支持显式监听 `0.0.0.0`，设置页展示 Mac 局域网 IPv4 代理地址，同时保持 Mac 本机系统代理与重放请求指向 `127.0.0.1`。HTTP 抓包无需证书，只有 HTTPS 解密才需要安装并信任根证书。

核心原则如下。

- **原生优先**，使用 SwiftUI + AppKit 并直接打包为 `.app`。
- **内核与界面解耦**，代理、TLS、HTTP 解析、映射、插件、存储在 `PacketLensCore`，界面只消费模型与动作。
- **代理能力优先**，先保证真实解密和转发，再逐步增加断点、脚本和限速等高级工具。
- **规则行为可解释**，匹配顺序、命中规则、最终上游地址都能在界面、HAR 与插件输入中追溯。
- **插件双通道**，内置 Swift 插件进程内运行，第三方插件以独立子进程运行，通过版本化 JSON 协议通信。
- **默认可用与可控**，默认开启局域网监听以便手机直接抓包，可切换为仅本机；不静默修改系统代理，不关闭上游证书校验，目录映射拒绝越界访问。

## 2. v0.3.56 已实现范围

### 2.1 代理与 TLS

1. 本地 HTTP 代理，默认开启「局域网设备（手机抓包）」并监听 `0.0.0.0:9090`，支持自定义端口，也可切换为「仅本机」监听 `127.0.0.1`。HTTP 明文抓包不依赖 Root CA，未安装证书时仍可正常抓取 HTTP 请求。
2. HTTPS 中间人解密，首次运行生成 Root CA，按 CONNECT 主机动态签发站点证书。
3. 上游 TLS 默认执行系统信任链和主机名校验，不关闭证书验证。
4. HTTP/1.1 持久连接，同一客户端连接可连续处理多个请求并复用上游连接。
5. 流式正文转发与有界预览，支持 Content-Length、Chunked 和 Connection-Close 响应。
6. gzip / deflate 自动解压用于展示和插件输入，原始报文仍按原字节转发。
7. HTTPS CONNECT 透传模式，以及按域名或通配符配置的 SSL 不拦截列表。
8. WebSocket 握手捕获与 101 后的原始字节双向转发。
9. 客户端应用识别（`lsof`）与上游远端 IP 记录。
10. 代理错误、连接复用失败、TLS 握手失败和映射失败都会生成可检查的失败记录。

### 2.2 工作台

1. 顶部内容类型筛选条包含全部、HTTP、HTTPS、WebSocket、JSON、Form、XML、JS、CSS、GraphQL、文档、媒体、其他。
2. 左侧栏包含固定 IP/URL 路径树、抓包类型过滤、应用程序分组、可展开折叠的域名/IP 路径树。插件中心、本地映射、远程映射、HTTPS 证书、导出 HAR 等收纳在顶部「工具」菜单，导入 HAR 仅位于文件菜单，清理全部流量位于文件菜单、请求菜单和窗口右上角工具栏。三栏之间可左右拖动，默认宽度比例约 21.6% / 25.7% / 52.7%；中间请求列表与选中请求摘要可上下拖动，默认约 53% / 47%；右侧 Request 与 Response 默认约 31.7% / 68.3%，默认比例为三栏 21.6% / 25.7% / 52.7%。
3. 中间区域按域名分组展示请求列表与选中请求摘要，列表列顺序为 状态点、ID、路径、客户端、方法、状态、响应、时间、持续时间、Request、Response；点击列头可排序并显示排序箭头；路径列只展示 path（不带域名与查询参数），优先占用剩余宽度，空间不足时在结尾省略（`…`）；列表仅保留置顶、收藏与备注标记，不再展示插件标注数量与映射来源徽标；摘要面板同时承载原右侧头部的方法/状态/协议徽标、主机端口、URL、重复/备注/收藏/固定等快捷操作、耗时与响应大小等 meta chips、备注以及阶段、响应代码、协议、总大小、远端 IP、客户端与内容类型等字段；右侧详情检查器不再重复展示头部，直接以 Request / Response 页签开始。
4. 右侧检查器包含 Request 的 Header / Query / Body / Form / Raw / Summary、Response 默认展示 Body（可切换 Header / Raw / TreeView / Summary）、总览、连接信息、时间线、异常说明和插件标注；Request 与 Response 可左右拖动，Query、Body 与 Summary 支持关键字筛选。TreeView 与 Key-Value 表支持点击选中和右键复制 Key / Value，对象与数组复制子树 JSON，行尾不显示复制图标。
5. 流量列表右键动作包含复制网址、复制 cURL、重复、编辑并重复、收藏、备注、启用或禁用该域名 SSL 代理、删除。复制 cURL 以可执行的 shell 多行续行命令输出，包含 URL、`-X` 方法、Host/Connection/自定义 Header、`--data-raw` 文本正文和 `--proxy http://localhost:端口`。`Content-Length`、`Proxy-Connection` 和 `Transfer-Encoding` 等由 curl 自动维护的头不会重复写入。
6. 证书管理包含状态、SHA-256 指纹、安装并信任、导出 CER、复制 PEM、打开目录、清理站点证书缓存。
7. 系统代理在用户确认后配置全部启用网络服务，停止抓包时自动关闭由本应用启用的代理。
8. 设置页默认选择「局域网设备（手机抓包）」，展示 Mac 本机代理地址和可复制的局域网手机代理地址。抓包过程中切换监听范围会自动重启代理，配置通过 `UserDefaults` 保存。应用默认使用「黑色风格」；设置页「外观」提供「跟随系统」与「黑色风格」，主窗口与设置窗口同步切换并持久保存，双向切换都会立即刷新。
9. 内置证书安装门户 `http://Mac局域网IP:端口/ssl` 自动返回安装页、iOS 描述文件和 Android CA 证书，设置页与证书管理页均提供二维码和当前局域网地址。局域网监听且检测到局域网 IP 时生成可扫码二维码，仅本机监听或未检测到 IP 时显示不可扫码提示。HTTP 抓包无需证书，只有 HTTPS 解密才需要安装根证书。
10. 侧栏「固定」支持固定 IP/域名或 URL，URL 按路径层级折叠；「固定」与「域名」均支持点击整行逐级展开或折叠，域名/IP 和路径右键可固定、新建本地映射、新建远程映射、切换 SSL 代理、仅查看和复制地址。Request 增加格式化 Body、Summary 与 Query/Body/Summary 筛选，Response 保留 TreeView，地址栏在局域网模式显示 `IP:端口`。顶部工具栏使用紧凑图标按钮（自左向右：清理全部流量、开始/停止抓包、系统代理、HTTPS 证书、插件中心、外观、设置），清理按钮在圆角边框内保留左侧留白，中间显示当前监听的 `IP:端口` 状态胶囊。
11. 应用启动后默认自动开始抓包。停止抓包、关闭主窗口、退出应用以及收到 `SIGTERM` / `SIGINT` 时停止代理并恢复本应用启用的系统代理；异常强杀后由系统回收端口，残留的系统代理归属标记在下次启动时清理。
12. 左侧栏底部提供域名/IP 筛选框，输入域名、IPv4/IPv6、端口或完整 URL 后实时过滤固定项与域名分组。筛选模式只展示匹配的固定项和域名/IP 路径树，支持展开、选中、右键菜单和清空恢复。
13. Map Local 的纯 JSON 响应与 Request/Response 的 Body 页复用 JSON 代码视图。Map Local 可编辑，Request/Response 只读；JSON 格式化保留 URI 斜杠与字段原始书写顺序，默认全部展开、可手动折叠，缩进对齐标线使用低对比度细线，折叠摘要由当前节点内容压缩生成。折叠状态点击最左侧箭头或摘要整行均可展开，展开状态只有最左侧箭头触发折叠。Request/Response 只读视图使用 AppKit `NSTextView` 渲染，支持跨行自由选择与 `⌘C` 复制；底部路径栏实时显示鼠标悬停字段的 JSONPath，离开后恢复提示文案。折叠、展开与搜索高亮变化时只增量替换发生变化的行并复用已高亮的行缓存，默认开启非连续布局；标尺绘制裁剪在自身 bounds 内，滚动后整体重绘行号与折叠箭头，避免与正文错位或覆盖顶部搜索栏。

### 2.3 映射工具

#### 规则模型与匹配语义

- `MappingConfiguration` 保存本地映射总开关、远程映射总开关、两组规则数组和规则顺序。
- 每条规则包含名称、启用状态、HTTP 方法、匹配 URL、匹配类型和“包含所有子路径”选项。
- 方法支持 `ANY` 或具体 HTTP 方法，匹配时忽略方法大小写。
- 匹配 URL 支持 `http://`、`https://` 前缀，也接受仅主机、带端口主机、主机加路径等形式。
- 通配符模式支持 `*` 和 `?`，使用 `fnmatch` 执行匹配。精确模式按完整规范 URL 比较。
- 域名和端口部分忽略大小写，路径部分保持大小写敏感。默认端口 80 和 443 会从规范 URL 中省略。
- 仅填写主机名时匹配该主机的所有端口、所有路径和查询参数。显式填写端口后只匹配该端口。
- 开启“包含所有子路径”后，规则会同时匹配精确路径、`路径/...` 子路径和同一路径携带 Query 的请求。
- 同一工具内从上到下匹配，第一条启用的命中规则生效。管理器底部和右键菜单提供上移、下移操作。
- 本地映射先于远程映射评估。当两种规则同时命中时，优先返回本地映射结果，避免不必要的上游访问。

#### Map Local

- Map Local 在请求头与请求正文读取完成后执行，命中后不建立上游连接。
- HTTP 请求直接返回本地响应。HTTPS 请求在 MITM 握手后直接返回本地响应，因此不需要上游证书或源站服务。
- 文件映射支持两种格式。纯文件把全部字节作为响应正文，根据扩展名推断 `Content-Type`。HTTP 消息文件以 `HTTP/1.1` 状态行开头，包含 Header 和 Body。
- 文件映射的响应编辑器支持直接编辑文件内容和粘贴 JSON / HTTP 消息。纯 JSON 自动进入代码视图，默认全展开、可手动折叠、行号、语法高亮、折叠摘要、内联修改、格式化和搜索定位；HTTP 消息继续使用原始文本编辑器，避免改写状态行和 Header。选中文件时保存会原子写回文件；清空文件路径后也可将内容作为规则的 `inlineBody` 内联保存，无需额外创建文件。内联 JSON 自动使用 `application/json; charset=utf-8`，内联 HTTP 消息保持状态行、Header 与正文。
- HTTP 消息格式支持 CRLF 与 LF 换行，自动解析状态码、原因短语和 Header，重新计算 `Content-Length`，把合法的 Chunked 正文解码后以定长正文返回。
- 映射响应移除旧的 `Connection`、`Keep-Alive`、`Proxy-Connection`、`Transfer-Encoding` 和旧的 `X-PacketLens-Map-Local`，由代理统一维护连接语义并写入新的 `X-PacketLens-Map-Local` 规则名。
- 目录映射把请求路径去掉开头 `/` 后映射为目录内的相对文件。根路径 `/` 或指向目录的路径使用该目录下的 `index.html`。
- 目录映射会先做 URL 解码，再拒绝包含 `..` 的路径段，并通过标准化路径与符号链接解析结果检查候选文件必须位于映射目录内。
- 映射文件不存在、HTTP 消息非法或路径越界时，代理返回 `500 Map Local Error`，并把该记录标为失败状态。

#### Map Remote

- Map Remote 在建立上游连接之前执行，直接修改实际连接使用的协议、主机、端口和目标路径。
- 协议、主机、端口、路径和查询字段留空时保持原请求对应部分。端口留空时沿用原端口。
- 查询字段可以带或不带前导 `?`，最终会规范为 origin-form 路径的一部分。
- 支持 `http` 与 `https` 之间跨协议映射，也适用于已解密 HTTPS WebSocket 握手的上游目标改写。
- 默认把 Host Header 改写为新目标主机。启用“在 Host 头中保留原始主机”后，继续发送匹配请求的原 Host，适合虚拟主机路由和灰度联调。
- 已有上游连接只有在协议、主机和端口都与映射后的目标相同时才会复用，否则关闭旧连接并重新建立上游连接。
- 流量记录保留客户端请求的原始 scheme、host、port 和 path，`remoteAddress` 表示实际连接到的上游 IP。

#### 映射可观测性

- `CaptureFlow` 新增 `mappedRuleName` 与 `mappingKind`。列表显示本地映射或远程映射徽标，详情页和概要页显示规则名称。
- 映射命中不改变插件 API 原有结构，插件快照新增 `mappedRuleName` 与 `mappedRuleKind`。
- HAR 1.2 导出的每条 entry 在 `_packetLens` 中写入 `mappedRuleName`、`mappingKind`、序号、客户端应用、远端 IP、备注、收藏与插件标注；HARImporter 可把这些内容还原为 CaptureFlow，并兼容 Chrome / Safari 等通用 HAR。
- 映射规则存储在 `~/Library/Application Support/PacketLens/Mappings/mappings.json`，采用原子写入。

### 2.4 插件

1. 内置 Swift 插件包含 MCP Server、性能与状态、敏感信息、安全响应头。
2. 外置进程插件使用 `plugin.json` 加可执行入口，通过 stdin/stdout JSON 协议通信，带超时与输出上限。
3. 插件输入包含 HTTP 与已解密 HTTPS 流量的 Header、Query、自动解压正文、应用、域名、远端 IP、内容类型和映射规则元数据。
4. 插件中心支持启停、重新加载和加载问题展示。
5. `PluginManifest` 支持可选 `capabilities` 字段，MCP 插件声明 `mcp`、`capture` 与 `mock` 能力；插件中心展示 MCP 服务状态、接入地址、Agent 接入命令、Mock 总开关和组合场景选择器。

### 2.5 MCP 抓包数据访问与 Mock

1. 内置插件 `MCP Server` 通过本地 Streamable HTTP 暴露 JSON-RPC 2.0 MCP 服务，支持 `initialize`、`ping`、`tools/list`、`tools/call`、`resources/list`、`resources/read`，默认监听 `127.0.0.1:9100`，入口为 `/mcp`。
2. `AppModel` 通过 Combine 订阅 `FlowStore.$flows`，持续写入线程安全的 `CaptureFlowSnapshotStore`，MCP 请求线程无需切换主线程即可读取最新抓包快照。
3. `capture_search` 使用统一规则筛选流量，支持序号、域名/IP、通配符域名、路径通配符、方法、协议类型、状态码、时间范围、Content-Type、客户端应用、Query、请求/响应 Header、关键字、请求/响应正文、耗时、字节数、错误、收藏、映射命中与是否包含活动请求。
4. `capture_stats` 输出匹配总数、总字节数、错误数，以及按域名/IP、接口路径、方法、状态码、内容类型聚合的数量与字节数。
5. `capture_get` 返回完整请求与响应信息，包括有序 Header、Query、解压后的正文或 Base64、原始正文、截断标记、状态、耗时、远端 IP、客户端、映射规则和插件标注。
6. `capture_export` 每条记录生成 `request.txt` 与 `response.txt`。单条导出使用 `<序号>_<日期时间>` 文件夹；多条导出自动再创建一层按接口路径命名的文件夹。写入后在内存注册 `file://` MCP Resource。
7. 导出消息保留完整 HTTP 起始行和 Header，并附加 `X-PacketLens-Capture-*` 元数据；支持解压的请求/响应正文会以可读正文写入并标记 `X-PacketLens-Capture-Body-Decoded: true`。
8. `resources/list` 返回已注册导出文件，`resources/read` 按 URI 返回文本或 Base64；`capture_export` 的 `includeFileContents` 可在总大小不超过 10 MB 时把文件作为 Embedded Resources 随工具结果返回。
9. Mock 配置保存为 `~/Library/Application Support/PacketLens/Mocks/mocks.json`，包含总开关、当前场景、接口规则、响应 case、参数路由和组合场景。
10. 接口规则复用 Map Local 的方法、通配符、精确匹配与子路径语义。命中后由 `MockResponseResolver` 在代理内直接返回响应，不访问上游。
11. 参数路由支持 `query`、`header`、`body_json`、`path` 四种来源。`body_json` 支持点路径和数组下标，条件支持等于、不等于、包含、存在、不存在和正则。
12. 每个接口支持多个响应 case，选择策略包括固定 case、循环切换、随机返回和条件匹配；循环游标保存在内存中并可由 MCP 重置。
13. 组合场景通过 `MockScenarioBinding` 同时绑定多个接口到指定 case。选择优先级为激活场景、参数路由、接口默认策略。
14. MCP Mock 工具覆盖状态查询、配置读写、接口与 case 增删改、参数路由、场景管理、循环重置、匹配预览与配置导入。
15. 命中 Mock 的响应附加 `X-PacketLens-Mock`、`X-PacketLens-Mock-Case`、`X-PacketLens-Mock-Mode` 和可选 `X-PacketLens-Mock-Scenario`，流量记录标记为「Mock 响应」。

### 2.6 网络条件

1. 工具菜单新增「网络条件…」入口，管理窗口支持全局总开关、规则列表、启用复选框、活跃状态、主机和网络配置摘要。
2. 同一时间只允许激活 1 个规则。启用一个规则时自动停用其它规则。规则可按精确主机名或 `主机:端口` 匹配，也可勾选「在系统范围内应用」作用于全部代理流量。
3. 内置预设包含 100% 丢包、非常糟糕的网络、慢速网络、中型网络、2G (EDGE)、3G、4G (LTE)、Wi-Fi、Wi-Fi 802.11ac 和自定义。3G 默认下载 780 kbps、上传 330 kbps、双向延迟 400 ms。
4. 自定义模式可编辑下载/上传带宽（kbps）、丢包率（%）和延迟（ms），并可开关带宽随机波动。
5. `NetworkConditionStore` 将配置持久化到 `~/Library/Application Support/PacketLens/NetworkConditions/network-conditions.json`，并支持热更新。
6. `NetworkThrottleController` 对上传和下载分别执行延迟、带宽节奏和丢包模拟。带宽按 kbps 转字节速率控制，默认在 55%-100% 上限范围内随机波动；部分丢包通过 TCP 重传延迟模拟，100% 丢包中断对应方向传输。
7. 节流接入 HTTP、HTTPS MITM、WebSocket 双向转发和 CONNECT 隧道字节流。主窗口底部显示当前生效的网络条件名称。

### 2.7 撰写（编辑并重复）与断点

1. 「编辑并重复…」升级为撰写窗口：顶部方法选择器和 URL 输入框，左侧 Request 与右侧 Response 使用可拖拽 HSplitView。
2. Request 页签包含 Header、Query、Body、Form、Raw：键值表可新增、删除、修改，末尾行显示「新 Key… / 新 Value…」占位；编辑 Query 同步改写 URL，编辑 Form 同步改写 `application/x-www-form-urlencoded` 正文；Body 与 Raw 使用带行号编辑器，Raw 修改通过校验后同步回结构化页签。
3. Response 在发送后展示状态码徽标、耗时与大小，以及 Header、Body、Raw 页签；发送沿用本地代理设置，抓包时经过代理并生成抓包记录。
4. 底部提供模板菜单（空白 GET、POST JSON、POST 表单、GraphQL、恢复原始请求）与「发送 ⌘↩」；抓包未启动时在底部提示请求会直接发送。
5. 断点规则入口位于「工具 → 断点规则…」（`⌘⇧B`），流量、域名和路径右键菜单提供「设置断点…」：先打开断点规则列表，再弹出断点规则编辑器，可选择 Request / Response 阶段。
6. 断点规则字段包含名称、启用、方法、匹配规则、匹配方式、包含子路径、Request 与 Response；复用 Map Local 的主机/路径/通配符匹配语义，并额外支持忽略查询参数的路径匹配。
7. `BreakpointController` 在 `ProxySession` 的请求发往上游前与响应写回客户端前暂停事务，将待处理断点暴露给界面；界面通过 `BreakpointWindowView` 编辑请求或响应并返回 `Continue / Execute / Abort` 决策。
8. `Continue` 在规则开启 Response 断点时会在响应阶段再次暂停；`Execute` 直接执行完成并跳过 Response 断点；`Abort` 返回 502 并将流量标记为失败。Response 阶段继续与执行都会直接完成。
9. 断点配置保存到 `~/Library/Application Support/PacketLens/Breakpoints/breakpoints.json`；停止抓包或退出应用时释放全部等待中的断点。

### 2.8 当前明确未实现

- HTTP/2 帧级解析。客户端到代理不协商 h2，HTTPS 抓包统一使用 HTTP/1.1。
- WebSocket 文本帧、二进制帧和 Ping/Pong 的结构化解析。当前完整转发字节并记录握手。
- 脚本化响应生成、黑白名单、系统级 QoS。
- 映射规则包导入导出、分组、云端同步和团队共享。
- SQLite 持久化、大流量落盘和历史会话恢复。
- 手机端无交互写入系统信任、仅 IPv6 局域网和远程设备代理。

## 3. 总体架构

```text
┌──────────────────────────────────────────────────────────────────────────────┐
│                           PacketLens.app (SwiftUI)                            │
│ 内容筛选 │ 侧栏 │ 流量列表 │ 双栏检查器 │ 映射 / Mock / 网络条件 │ 证书 / 插件 │
│                    MCP Server · 127.0.0.1:9100/mcp                             │
└───────────────────────────────────┬──────────────────────────────────────────┘
                                    │ ObservableObject / async actions
┌───────────────────────────────────▼──────────────────────────────────────────┐
│                                PacketLensCore                                │
│                                                                              │
│  ProxyEngine (POSIX Listener)                                                │
│      ├── Plain HTTP Session ───────────────┐                                 │
│      ├── CONNECT MITM Session ── TLS ──────┼──► HTTPStreamReader/Writer      │
│      └── CONNECT Tunnel Relay / WebSocket  │             │                    │
│                                            │             ▼                    │
│  MappingRuleStore ──► MappingEngine ───────┤        CaptureFlow                │
│                           ├── Map Local    │             │                    │
│                           └── Map Remote   │             ▼                    │
│  MapLocalResponseResolver                  │   PluginManager                   │
│  MockRuleStore ──► MockResponseResolver    │     ├── Built-in Plugins          │
│  MCPMockServer / MCPMockToolService        │     └── External Process          │
│  NetworkConditionStore ──► NetworkThrottle │                                   │
│  CertificateAuthority ── OpenSSL ── Leaf   │                                   │
│  SecureTransportChannel (TLS Server/Client)│             │                    │
│  ClientProcessResolver / HTTPContentDecoder│             ▼                    │
│                                            └────────► FlowStore ──► HARExporter│
└──────────────────────────────────────────────────────────────────────────────┘
```

更完整的组件图见 `docs/diagrams/architecture.png`、`docs/diagrams/architecture.svg` 和 `docs/diagrams/architecture.mmd`。

## 4. 模块职责

| 模块 | 职责 | 关键类型 |
| --- | --- | --- |
| 代理引擎 | 监听回环地址、管理连接、分配序列、停止与清理 | `ProxyEngine`、`ProxySession` |
| 字节流抽象 | 统一 POSIX Socket 与 Secure Transport 的读、写、关闭和非阻塞读取 | `ByteStream`、`RawSocketStream`、`SecureTransportChannel` |
| HTTP 流解析 | 持久连接、多请求循环、Header 与正文读写、Chunked 与 Content-Length | `HTTPStreamReader`、`HTTPMessageParser` |
| TLS 与证书 | Root CA 生成、站点证书签发、PKCS#12 导入、系统信任检查 | `CertificateAuthority`、`TLSFailure` |
| 内容解码 | gzip / deflate 解压与展示用格式转换 | `HTTPContentDecoder` |
| 客户端识别 | 根据源端口识别发起请求的本地进程和 PID | `ClientProcessResolver` |
| 网络配置 | 监听地址解析、局域网模式开关、手机代理地址发现和配置持久化 | `ProxyConfiguration`、`LANAddressResolver`、`AppModel` |
| 证书安装门户 | 识别当前局域网 IP:端口上的 `/ssl` 证书入口（兼容 `packetlens.local`），返回 HTML、iOS 描述文件和 Android CA | `CertificatePortal` |
| 固定 URL 树 | 固定 IP/URL 后按 host 与路径前缀构建可折叠 URL 树，并支持按域名/IP/端口/URL 筛选 | `PinnedURLTree`、`PinnedHostSection`、`PinnedPathNode` |
| 结构化载荷 | 解析 JSON / Form 为 TreeView，并按关键字保留匹配分支 | `StructuredPayloadParser`、`StructuredPayloadValue` |
| JSON 代码视图 | JSON 格式化、括号层级折叠分析、折叠摘要生成、大小写不敏感搜索与匹配导航、按行分析字段 JSONPath、折叠选区展开复制 | `JSONCodeFormatter`、`JSONCodeAnalyzer`、`JSONCodePreview`、`JSONCodeSearch`、`JSONCodePathAnalyzer`、`JSONCodeSelectionExpander` |
| 映射规则 | 映射模型、JSON 持久化、模式匹配、优先级决策和远程目标改写 | `MappingConfiguration`、`MappingRuleStore`、`MappingEngine` |
| 本地映射解析 | 文件读取、HTTP 消息解析、目录相对路径解析和越界防护 | `MapLocalResponseResolver`、`MappedLocalResponse` |
| Mock 规则与场景 | Mock 接口、case、参数路由、选择策略、场景绑定、持久化和循环游标 | `MockConfiguration`、`MockEndpoint`、`MockResponseCase`、`MockScenario`、`MockRuleStore` |
| Mock 响应 | 条件求值、参数匹配、场景覆盖、状态码/响应头/正文生成和调试标记 | `MockRequestFieldExtractor`、`MockResponseResolver` |
| MCP 服务 | 本地 Streamable HTTP、JSON-RPC 2.0、抓包规则筛选、详情读取、双文件导出、Resources 读取与 Mock 配置 | `MCPMockServer`、`MCPMockToolService`、`CaptureFlowSnapshotStore`、`CaptureFlowMatcher`、`CaptureTrafficExporter`、`MCPResourceRegistry` |
| 网络条件 | 预设/自定义规则、主机与全局匹配、单规则激活、持久化、带宽/延迟/丢包节流 | `NetworkConditionsConfiguration`、`NetworkConditionRule`、`NetworkConditionStore`、`NetworkThrottleController`、`ThrottledByteStream` |
| 数据模型 | HTTP、HTTPS、WebSocket、隧道、状态、应用、域名、Query、映射和标注 | `CaptureFlow`、`HTTPBody`、`PluginAnnotation` |
| 状态与筛选 | 环形缓存、应用与域名分组、内容类型过滤、搜索 | `FlowStore`、`FlowFilter`、`ContentFilter` |
| 插件系统 | 发现、启停、执行、错误隔离和结果标注 | `PluginManager`、`PacketLensPlugin`、`ExternalProcessPlugin` |
| 重放 | 根据抓包生成 `URLRequest` 与 cURL，支持编辑后重发；cURL 保留 POST 文本正文、续行符与本地代理参数 | `FlowReplayBuilder` |
| 系统集成 | 证书安装、系统代理配置、导出 | `SystemProxyManager`、`AppModel` |
| 界面 | 可拖拽三栏工作台、选中请求摘要、带 Summary 的双栏检查器、弹窗尺寸自适应与位置恢复、外观主题、映射管理器、证书页、插件页、设置 | `RootView`、`SidebarView`、`FlowListView`、`SelectedRequestSummaryPane`、`FlowDetailView`、`InspectorSummaryView`、`MapLocalViews`、`MapRemoteViews` |

## 5. 核心数据流

### 5.1 明文 HTTP 持久连接

1. 客户端连接本地代理并发送绝对 URI 请求。
2. `ProxySession` 解析请求头与正文，立即发送一条 `active` 流量记录。
3. 读取完整正文后，`ProxySession` 从 `MappingRuleStore` 获取规则快照并调用 `MappingEngine.decision`。
4. 未命中映射时，`HTTPMessageParser` 构造上游请求，移除代理专用头并维护 `Connection` 语义。
5. 代理向源站转发请求，流式回写响应并捕获有界正文。
6. 响应结束后用同一 `flow.id` 更新为 `completed`，交给插件管线，再显示到列表。
7. 客户端仍可继续在同一连接上发送下一个请求。上游失效时自动重连。

### 5.2 HTTPS MITM

1. 客户端发送 `CONNECT host:port HTTP/1.1`。
2. 若域名不在 SSL 不拦截列表且 MITM 开启，`CertificateAuthority` 为 `host` 生成或读取站点证书，SAN 支持 DNS 与 IP。
3. 代理向客户端返回 `200 Connection Established`，作为 TLS 服务端与客户端握手。
4. 握手完成后进入 HTTP/1.1 事务循环。每次请求都会先经过映射决策。
5. 未命中本地映射时，代理根据路由目标建立或复用上游 TLS 连接，并用系统信任链校验上游证书。
6. 下一次请求继续复用客户端 TLS 和匹配的上游 TLS 连接。

### 5.3 SSL 不拦截与证书固定

1. 当 MITM 关闭、域名匹配不拦截规则，或站点证书生成失败时，代理回退到 CONNECT 透传。
2. 透传模式记录目标、状态、上下行字节数与耗时，不读取 TLS 明文，也不执行 URL 级映射。
3. 对证书固定应用，可在列表右键域名选择“禁用 SSL 代理”，更新规则并按需重启代理。

### 5.4 WebSocket

1. 上游返回 `101 Switching Protocols` 后，代理保留 `Upgrade` 与 `Connection: Upgrade` 语义并转交客户端。
2. 代理先转发双方已缓冲的初始字节，再通过 `poll` 在单线程内轮询两个字节流。
3. 每侧可读时调用 `readAvailable`，原始字节原样写入另一侧，避免并发访问同一个 TLS 上下文。
4. 连接关闭后生成 `websocket` 类型记录，记录握手与累计转发字节数。
5. 握手请求在连接上游前同样支持 Map Local 与 Map Remote。命中远程映射时，记录会保留原始握手 URL 与映射规则信息。

### 5.5 Map Local 请求流

1. 请求正文读取完成后，`MappingEngine.decision` 返回 `.local(rule)`。
2. `MapLocalResponseResolver.resolve` 根据规则路径解析目标文件，目录规则会根据请求路径查找相对文件。
3. 代理解析纯正文或 HTTP 消息，规范 Header 与 `Content-Length`，写入 `X-PacketLens-Map-Local`。
4. 响应直接写回客户端，不执行 DNS 解析或上游连接。
5. 记录写入 `mappedRuleName`、`mappingKind = map_local`、`remoteAddress = nil`，随后进入插件管线。
6. 解析失败时，客户端收到 `500 Map Local Error`，记录标为 `failed` 并附带错误说明。

### 5.6 Map Remote 请求流

1. 请求正文读取完成后，`MappingEngine.decision` 返回 `.remote(rule)`。
2. `MappingEngine.applyRemote` 组合原请求与规则字段，生成新的 `ResolvedRequestTarget` 和 Host Header。
3. 代理检查已有上游连接是否与路由后的协议、主机和端口一致。一致则复用，否则重建上游连接。
4. 代理使用路由后的目标发送 origin-form 请求，响应仍返回给原客户端。
5. 记录保留客户端原始 URL，写入 `mappedRuleName`、`mappingKind = map_remote` 和实际 `remoteAddress`。

### 5.7 映射匹配与优先级

1. Mock 总开关开启时，`MockRuleStore.resolve` 先检查启用中的 Mock 接口。命中后按「激活场景 → 参数路由 → 接口策略」选择 case，由 `MockResponseResolver` 直接生成响应，不访问上游。
2. Mock 未命中时，`MappingEngine` 把请求目标规范化为不带 scheme、省略默认端口的 `authority + path + query`。
3. 开启本地映射时，按顺序检查启用中的本地规则。第一条命中规则立即返回 `.local(rule)`。
4. 本地映射未命中或未开启时，开启远程映射则按顺序检查启用中的远程规则。
5. 远程映射未命中时返回 `.none`，代理按原目标转发。
6. 规则顺序由管理器保存，上下移动规则会立即持久化并影响后续请求。

### 5.8 局域网手机抓包

1. 默认配置开启「局域网设备（手机抓包）」，手机可直接访问 Mac 局域网地址。
2. 需要仅限本机时，可在设置中切换为「仅本机」，或在抓包过程中切换并自动重启代理。
3. `ProxyConfiguration.listenHost` 在局域网模式下返回 `0.0.0.0`，`ProxyEngine` 在全部 IPv4 接口监听。
4. `LANAddressResolver` 枚举活跃的 Wi-Fi 或以太网 IPv4 地址，界面展示 `Mac局域网IP:端口` 并提供复制按钮。
5. `ProxyConfiguration.localProxyHost` 仍然返回 `127.0.0.1`，因此 Mac 系统代理、App 重放和本机命令不会被错误配置为 `0.0.0.0`。
6. 手机与 Mac 连接同一 Wi-Fi 后，在手机 Wi-Fi 设置中填写手动代理。首次监听时 macOS 防火墙可能请求允许传入连接。
7. HTTPS 流量需要用户在手机上安装并信任 PacketLens Root CA。完成后手机解密流量与 Mac 本机流量进入同一 `FlowStore` 和插件管线。
8. 手机浏览器访问 `http://Mac局域网IP:端口/ssl`（设置页、证书页和二维码都会给出当前地址）时，代理在连接上游前由 `CertificatePortal` 返回证书安装页、iOS `.mobileconfig` 或 Android DER 证书，不需要从 Mac 传文件。

### 5.9 MCP 抓包数据与 Mock 请求流

1. 插件中心启用 `MCP Server` 后，`AppModel` 启动 `MCPMockServer`，默认绑定 `127.0.0.1:9100`。服务随应用退出或插件停用关闭。
2. `FlowStore` 每次更新都会同步到 `CaptureFlowSnapshotStore`。MCP 调用 `capture_search`、`capture_stats`、`capture_get` 时直接读取该快照，不阻塞代理线程。
3. `capture_export` 先使用统一筛选器匹配并排序，再写入 `<root>/<接口路径>/<序号_日期>/request.txt` 与 `response.txt`，最后把两个文件注册到 `MCPResourceRegistry`。
4. 智能体通过 `POST /mcp` 发送 JSON-RPC 2.0 请求。`MCPMockServer` 解析 HTTP Head 与正文，交由 `MCPMockToolService` 执行工具调用或 `resources/list`、`resources/read`。
5. `MCPMockToolService` 对接口、case、参数路由、场景与总开关进行校验并原子写入 `mocks.json`。配置中的接口和 case 引用关系在写入前校验。
6. 代理收到请求后构造 `MockRequestContext`，包含方法、规范化目标、请求头和完整请求正文。
7. `MockRuleStore.resolve` 在锁内匹配接口并按优先级选择 case；只有 `cycle` 策略会推进循环游标，`preview` 调用不会消费游标。
8. `MockResponseResolver` 生成状态码、响应头和正文，并附加 `X-PacketLens-Mock*` 调试头。`ProxySession` 复用与 Map Local 相同的连接保持和流量记录逻辑，记录 `mappingKind = mock`。

### 5.10 网络条件节流流

1. 工具菜单打开「网络条件」后，`NetworkConditionsManagerView` 读取 `NetworkConditionsConfiguration`，列表中只保留一个启用规则。
2. 每个 HTTP/HTTPS 事务开始时，`ProxySession` 按原始请求目标 Host/Port 调用 `NetworkConditionStore.resolve`，支持精确主机/端口和全局范围。
3. 命中规则时创建 `NetworkThrottleContext`，分别构造上传和下载的 `NetworkThrottleController`。控制器独立维护首次延迟和发送节奏。
4. 下载方向用 `ThrottledByteStream` 包装 `clientStream`，响应头、流式正文和 Mock/MapLocal/Portal 响应都经过写入节流。上传方向用包装后的上游流发送请求头与正文。
5. WebSocket 与 CONNECT 隧道的两条泵线程在写入前调用对应控制器，支持延迟、限速、部分丢包重传延迟和 100% 丢包中断。
6. 带宽按 kbps 换算字节速率并在上限内随机波动，延迟每条连接每个方向应用一次，部分丢包通过重传延迟模拟，100% 丢包返回失败结果。

## 6. 数据模型

`CaptureFlow` 包含以下信息。

- 标识字段包含 `id`、`sequence`、`connectionID`、`startedAt`、`durationMs`。
- 分类字段包含 `kind`、`scheme`、`host`、`port`、`method`、`path`。
- 状态字段包含 `state`、`statusCode`、`errorMessage`。
- 来源字段包含 `clientAppName`、`clientPID`、`remoteAddress`。
- 报文字段包含 `request`、`response`，`HTTPBody` 保存预览、真实大小和截断标记。
- 映射字段包含 `mappedRuleName` 与 `mappingKind`，取值有 `map_local`、`map_remote`、`mock` 或 `nil`。
- 用户信息包含 `isFavorite`、`note`。
- 插件信息包含 `annotations`。
- 派生信息包含 `contentType`、`contentCategory`、`queryParameters`、解压后的请求与响应正文。

`ProxyConfiguration` 在原有代理参数之外新增 `allowLANConnections`，并提供 `listenHost` 与 `localProxyHost` 两个派生地址。

`MappingConfiguration` 包含 `mapLocalEnabled`、`mapRemoteEnabled`、`localRules` 和 `remoteRules`。

`MapLocalRule` 包含 `name`、`isEnabled`、`method`、`matchPattern`、`matchType`、`includeSubpaths`、`targetType` 和 `path`。

`MapRemoteRule` 在匹配字段之外还包含 `scheme`、`host`、`port`、`path`、`query` 和 `preserveHostHeader`。

`MockConfiguration` 包含 `isEnabled`、`activeScenarioID`、`endpoints` 和 `scenarios`。

`MockEndpoint` 包含匹配字段、`strategy`、`defaultCaseID`、`parameterRoutes` 与 `cases`。`strategy` 取值为 `fixed`、`cycle`、`random` 或 `conditional`。

`MockResponseCase` 包含状态码、原因短语、内容类型、自定义响应头、正文、Base64 标记与条件数组。

`MockParameterRoute` 包含来源、参数键和「参数值 → case」表。`MockScenario` 包含 `bindings` 数组，每个绑定把一个接口固定到该场景使用的 case。

`BreakpointConfiguration` 包含 `isEnabled` 与 `rules`；`BreakpointRule` 包含 `name`、`isEnabled`、`method`、`matchPattern`、`matchType`、`includeSubpaths`、`breakOnRequest` 与 `breakOnResponse`。
`BreakpointPendingItem` 描述等待处理的断点（阶段、规则、客户端地址、请求与可选的响应快照）；`BreakpointRequestEdit` 与 `BreakpointResponseEdit` 描述用户在断点窗口中提交的修改。

## 7. 界面设计

### 7.1 整体结构

- 顶部内容筛选条横贯窗口，便于按协议与资源类型快速缩小范围。
- 三栏为可左右拖动的分栏，包含侧边栏、流量列表与选中请求摘要、详情检查器，允许按需压缩侧栏或列表并把空间让给右侧检查器。
- 中间区域使用上下分栏：上方为按域名分组的请求列表，下方为当前选中请求的摘要，两部分之间的分隔线可上下拖动。
- 顶部工具栏使用紧凑图标按钮，监听的 `IP:端口` 状态胶囊位于中间；应用默认「黑色风格」，设置页「外观」支持「跟随系统」和「黑色风格」两种模式，选择会持久保存。
- 视觉配色以中性深色工作台为基准：主背景 `#1d2021`、面板和工具栏 `#242629`、列表空白 `#1e1e1e`、请求行 `#26282a`、选中行 `#464745`、URL 详情头部 `#171819`、主文字 `#e6e6e6`、次文字 `#a0a0a1`。浅色模式使用同一套中性层级映射。
- 只有响应码、状态、错误和警告等关键状态使用语义色：成功 `#28ca42`，4xx/警告使用琥珀色，5xx/错误使用红色。方法与协议使用中性灰色胶囊，URL、Query、Header、Response 键值均为浅灰文字，不使用蓝色高亮。
- 侧栏图标统一为 11-12pt 中性灰线稿；选中行使用整行灰色背景，不添加蓝色左侧竖条；请求列表选中行使用整行 `#464745` 背景，突出当前 URL 而不引入额外高饱和色。
- 字体层级为侧栏行 12pt、列表列头 11pt、列表行 10.5-11.2pt 等宽、详情标题 14.5pt、Request/Response 面板标题 13pt、页签 10.5-11.5pt、键值表 11pt 等宽。
- 侧边栏提供本地映射与远程映射入口，并显示工具开关状态与启用规则数量。
- 应用图标与空状态、设计图标题栏统一使用白底橘黄色艺术字品牌标识 `iNet`（右下角带 `>_` 提示符），同时提供 1024 PNG 与多尺寸 `.icns`。
- 底部状态栏显示流量统计、录制状态和系统代理状态。
- 窗口关闭会停止抓包并退出应用；正常退出前执行同步清理，避免留下仍在监听的代理或失效的系统代理配置。
- 大尺寸 sheet 会按当前宿主窗口顶部与屏幕可见区域计算最大高度，避免超出屏幕；嵌套 sheet 关闭后恢复父窗口及祖先窗口原始 origin，避免整窗下沉。

### 7.2 检查器

- Request 与 Response 左右并排并支持左右拖动调整宽度。
- Header 使用键值表，每行可复制。Query 展示解码后的参数。Body 展示格式化 JSON、Form 或 XML，并提示 gzip 解压与截断。JSON Body 使用带行号、语法高亮、折叠箭头和搜索栏的代码视图，默认全部展开、可手动折叠，搜索命中会高亮全部结果并自动展开、滚动到当前匹配行。复制包含折叠行的选区时会展开为折叠节点的完整源内容，不包含摘要省略号。Request / Response 的只读 JSON Body 使用 AppKit `NSTextView` 渲染，支持跨行自由框选并用 `⌘C` 复制；视图底部固定一条路径栏，实时显示鼠标悬停字段的 JSONPath，鼠标移到行号区时同样联动，离开后恢复提示文案。TreeView 以可展开树展示结构化载荷。Raw 展示重组后的原始报文。Summary 按分组展示请求/响应的状态、连接、数据与耗时等字段，并支持关键字筛选。
- Header、Query、Summary 等 Key-Value 表支持点击选中一行，并通过右键菜单复制 Key 或 Value。TreeView 行支持单击选中并保留整行展开/折叠，右键复制 Key 或 Value；对象和数组节点复制对应子树格式化 JSON，字符串、数字、布尔和 null 复制原始值。
- 顶部保留方法、状态、协议、URL、耗时、传输大小、客户端应用、远端 IP、内容类型和映射规则信息。
- 插件标注在列表显示数量徽标，并在插件页签完整展示。

### 7.3 映射管理器与编辑器

- 本地映射管理器和远程映射管理器均提供总开关、规则表格、新建、删除、编辑、复制、启停、上移、下移和右键菜单。
- 规则表格展示启用状态、名称、方法、匹配模式、子路径选项和映射目标。
- 本地映射编辑器展示匹配规则、文件或目录类型、路径选择、状态提示和可编辑响应区。编辑器会自动识别 JSON 与 HTTP 消息格式。
- 本地映射编辑器和远程映射编辑器的标题栏左上角提供关闭按钮，右侧提供「保存 ⌘S」按钮，按钮内以等宽小徽标标注快捷键，便于随时触发保存；底部仍保留「保存映射 (⌘S)」按钮并绑定原有 `⌘S` 快捷键。所有二级窗口（插件中心、证书、映射、网络条件、断点、备注、编辑并重复等）均为标准 macOS 独立窗口，标题栏自带系统关闭/最小化/缩放按钮，可自由调整大小。
- 本地映射响应区提供粘贴、清空和格式化按钮，以及行数、字节数统计。纯 JSON 使用可编辑的 AppKit 文本视图，默认全展开、可手动折叠、行号、语法高亮、折叠摘要，支持跨行自由选择、块删除/剪切/复制/粘贴和连续输入（删除整行后可继续删除），折叠状态下开始编辑会自动展开折叠后再编辑，并保留搜索定位与悬停 JSON 路径栏。HTTP 消息继续使用等宽文本编辑器。路径留空时状态提示「内联响应已就绪」，保存后直接使用规则内嵌内容；选择文件时保存写回文件。
- 远程映射编辑器展示协议、主机、端口、路径、查询、Host 保留选项和实时目标摘要。输入留空时提示保持原请求对应部分。
- 映射窗口支持 `⌘⇧L` 与 `⌘⇧R` 全局入口。
- 设置页提供「仅本机」与「局域网设备（手机抓包）」分段选择器，默认选择局域网模式；展示 Mac 本机代理、手机代理地址和 HTTPS 证书安装页二维码，并提示防火墙、HTTPS 证书与端口冲突。抓包过程中切换监听范围会自动重启代理。
- 局域网模式下的主地址栏和证书页展示 `局域网 IP:端口`，而不是回环地址；HTTP 与 HTTPS 证书需求在设置页和证书页明确区分。
- 菜单栏「文件」提供开始/停止抓包、导入 HAR（⌘⇧I）、清理全部流量（⇧⌘⌫）；「请求」菜单在批量操作之后提供清理全部流量；「工具」菜单集中提供插件中心、本地映射、远程映射、HTTPS 证书、导出 HAR、复制代理命令和复制 MCP 接入地址。
- 侧栏顶部「固定」分组按 host 展示固定 IP 和 URL 的可折叠路径树；「域名」分组按 host 与路径层级构建可展开折叠的路径树，节点显示请求数量。固定树和域名树均支持右键菜单，可固定或取消固定、新建本地或远程映射、切换该域名 SSL 代理、仅查看或复制地址。右键新建映射会直接打开预填匹配规则的映射编辑器。
- Request 面板提供 `Body` 格式化文本；Response 面板提供 `Body` 格式化文本与 `TreeView` 树形结构页签；Query、Body、TreeView 均带筛选输入框和匹配计数。JSON Body 的筛选栏还提供上一项/下一项按钮、当前匹配序号、全量高亮和自动展开定位，搜索回车查找下一项。
- 证书管理页新增手机抓包步骤，说明 iPhone 完整信任根证书和 Android 用户 CA 的差异。
- 设置页「HTTPS 证书安装页」与证书管理页均显示二维码，二维码内容为当前局域网证书安装入口，可直接复制或用浏览器打开。

### 7.4 MCP 与品牌

- 插件中心新增「MCP 服务」卡片，展示运行状态、`http://127.0.0.1:9100/mcp` 地址、Agent 接入命令、重启按钮、Mock 总开关、接口/case/场景计数和组合场景选择器。
- 停用 `MCP Server` 插件时服务立即停止，重新启用后自动恢复；应用退出时关闭监听。
- 流量列表显示「Mock 响应」徽标，请求详情显示命中接口与 case。
- 应用图标采用白底橘黄色艺术字 `iNet`（带 `>_` 提示符），空状态和设计图标题栏复用同一 `BrandMarkView`。

### 7.5 网络条件窗口

- 管理窗口采用参考图的列结构：启用、名称、状态、主机、网络配置文件。顶部提供「启用网络条件」总开关，提示「一次只能激活 1 个规则」。
- 列表底部提供新建、删除、编辑和复制按钮，支持双击编辑与右键菜单；当前生效规则显示在底部右侧。
- 编辑器提供名称、主机（仅主机和端口）、「在系统范围内应用」复选框、预设配置文件下拉框以及下载/上传参数卡片。
- 预设模式下参数卡片显示「带宽: < 780 kbps」「丢弃的数据包: 0.0%」「延迟: 400.0 ms」；切换「自定义」后同一位置变为可编辑输入框。
- 底部说明带宽会在上限范围内随机波动，并提供「随机带宽波动」开关，方便在真实抖动与稳定复现之间切换。
- 主窗口底部状态栏在启用网络条件时显示当前规则名称。

界面图见以下文件。

- 主工作台 `docs/design/ui-mockup.png`
- 浅色模式主工作台 `docs/design/ui-mockup-light.png`
- 中间请求列表与选中请求摘要上下分栏 `docs/design/traffic-summary-split.png`
- 请求列表多选与批量操作 `docs/design/traffic-multiselect.png`
- Request / Response Summary 页 `docs/design/detail-summary.png`
- 外观设置（跟随系统 / 黑色风格） `docs/design/settings-appearance.png`
- 插件中心与 MCP 服务 `docs/design/mcp-plugin.png`
- MCP 使用说明与示例窗口 `docs/design/mcp-guide.png`
- 扩展插件指南窗口 `docs/design/plugin-extension-guide.png`
- 网络条件管理器 `docs/design/network-conditions.png`
- 网络条件编辑器（3G 预设） `docs/design/network-condition-editor.png`
- 网络条件编辑器（自定义参数） `docs/design/network-condition-custom.png`
- 白底橘黄色艺术字 iNet 应用图标 `docs/design/app-icon.png`
- 展开的域名/IP 路径树与固定树 `docs/design/sidebar-domain-tree.png`、`docs/design/sidebar-pinned.png`
- 局域网设置 `docs/design/settings-lan.png`
- 固定 URL 路径树 `docs/design/sidebar-pinned.png`
- 侧栏域名/IP 筛选 `docs/design/sidebar-domain-filter.png`
- Response TreeView `docs/design/inspector-treeview.png`、`docs/design/inspector-treeview-filter.png`
- Request 格式化 Body `docs/design/request-body-format-filter.png`
- Response JSON Body 代码视图 `docs/design/json-body-editor.png`
- 证书安装门户 `docs/design/certificate-portal.png`
- 本地映射管理器 `docs/design/map-local.png`
- 本地映射编辑器 `docs/design/map-local-editor.png`
- 本地映射内联 JSON 编辑器 `docs/design/map-local-editor-inline.png`
- 远程映射管理器 `docs/design/map-remote.png`
- 远程映射编辑器 `docs/design/map-remote-editor.png`
- 撰写窗口（编辑并重复）`docs/design/replay-editor.png`、`docs/design/replay-editor-response.png`、`docs/design/replay-editor-body.png`、`docs/design/replay-editor-raw.png`
- 断点规则管理器与编辑器 `docs/design/breakpoint-manager.png`、`docs/design/breakpoint-editor.png`
- 断点窗口（Request / Response 阶段）`docs/design/breakpoint-window-request.png`、`docs/design/breakpoint-window-response.png`

### 7.6 撰写窗口与断点窗口

- 撰写窗口（编辑并重复）布局：顶部为方法选择器与 URL，下面是 Request / Response 可拖拽分栏，底部是模板菜单与发送按钮。Request 使用 Header / Query / Body / Form / Raw 页签，Response 使用 Header / Body / Raw 页签；键值表支持行内编辑与删除，Raw 页签显示带行号的完整 HTTP 报文与有效性状态。
- 断点规则管理器展示名称、方法、匹配规则以及 Request / Response 复选列，支持新建、删除、编辑、复制、上移、下移和右键菜单；规则编辑器提供名称、匹配规则、方法、匹配方式、子路径和 Request / Response 断点开关。
- 断点窗口为独立 AppKit 窗口（标题「断点」，`⌘⇧D` 再次打开），这样即使断点规则管理器仍在弹出状态，命中断点时也能正常显示；窗口顶部是待处理与已处理断点列表（ID、URL、客户端、方法、状态、响应、时间、持续时间、Request / Response 大小），下方根据阶段展示可编辑请求或以左右分栏展示只读请求与可编辑响应；底部提供 Continue ⌘.、Abort ⌘\、Execute ⌘↩。
- 设计图：`docs/design/replay-editor.png`、`docs/design/replay-editor-response.png`、`docs/design/replay-editor-body.png`、`docs/design/replay-editor-raw.png`、`docs/design/breakpoint-manager.png`、`docs/design/breakpoint-editor.png`、`docs/design/breakpoint-window-request.png`、`docs/design/breakpoint-window-response.png`。

## 8. 安全与稳定性

- 默认开启局域网监听以支持手机抓包，设置页可切换为仅监听 `127.0.0.1`。
- Root CA 私钥权限设为 `0600`，目录权限设为 `0700`。
- 上游 TLS 默认执行系统信任与主机名校验，不提供默认关闭校验。
- 不静默修改系统代理或安装根证书。
- 为了让「编辑并重复」和「重复」能重放任意 `http://` 请求，Info.plist 开启 `NSAppTransportSecurity → NSAllowsArbitraryLoads`；该豁免只服务于用户的显式重放操作。
- 请求头限制 64 KB，请求体限制 16 MB，正文预览限制可配置。
- 每个连接独立会话与超时，慢连接不阻塞 UI。
- 本地映射目录拒绝包含 `..` 的路径段、URL 编码穿越以及指向目录外部的符号链接。
- 本地映射文件由用户显式选择或输入，代理不会接受客户端控制映射目标路径。
- 映射规则文件采用原子写入，避免应用异常退出时留下半写入 JSON。
- Mock 配置同样采用原子写入，MCP 修改接口、case、参数路由和场景时校验 UUID 引用关系，删除 case 会清理路由和场景中的引用。
- 网络条件配置原子写入，主机匹配只接受精确主机名和 `主机:端口`，拒绝通配符、正则、路径和无效端口。
- MCP 服务只绑定 `127.0.0.1`，默认端口 `9100`，随插件启停和应用退出关闭；HTTP 请求头限制 256 KB、正文限制 4 MB。
- 局域网监听默认开启，用户可切换为仅本机；`0.0.0.0` 只用于服务端监听，不会成为 Mac 本机代理目标。
- 局域网模式会暴露本机代理到同一网络，界面提示仅在可信测试网络使用，并提示 macOS 防火墙放行。
- 外置插件独立进程，默认 5 秒超时和 1 MB 输出上限，当前无系统沙箱。
- 界面默认遮罩 Authorization、Cookie 与敏感 Query 参数，导出和复制前仍需人工确认。

## 9. 技术决策与风险

- **POSIX Socket + Secure Transport**，当前环境的 `NWListener` 监听返回 `EINVAL`，因此使用 POSIX Socket 负责连接，Secure Transport 负责 TLS。该组合已在当前 macOS 验证 TLS 双向握手与系统信任校验。
- **Secure Transport 已标记废弃**，它对 TLS 1.2 稳定，但对 TLS 1.3 和 HTTP/2 支持不足。后续计划迁移到 Network.framework 或 SwiftNIO + BoringSSL。
- **证书生成依赖系统 OpenSSL**，macOS 自带 `/usr/bin/openssl`（LibreSSL），当前用于生成 Root CA、站点证书和 PKCS#12。
- **客户端应用识别依赖 `lsof`**，实现简单、结果可解释。高并发时可改为 `libproc` 缓存，降低进程启动开销。
- **映射在代理事务循环中同步决策**，规则集较小，读取内存快照开销低。后续规则数量很大时可加入索引和正则匹配。
- **局域网模式拆分监听地址和本机访问地址**，监听使用 `0.0.0.0`，Mac 系统代理、重放和本地命令固定使用 `127.0.0.1`，避免 macOS 系统代理写入通配地址。
- **上游连接使用多地址并行回退**，解析到 IPv6 与 IPv4 时以 250ms 间隔启动候选连接并采用先成功者，避免 IPv6 不可达时拖慢或阻断可用的 IPv4 上游连接。
- **动态站点私钥仅驻留内存**，macOS 15 及以上在 `SecPKCS12Import` 中启用 `kSecImportToMemoryOnly`，避免系统把临时站点私钥写入登录钥匙串并触发签名授权弹窗。
- **手机配置采用手动代理与手动安装根证书**，降低静默修改手机网络和信任链的风险。当前仅支持 IPv4 局域网发现。
- **映射记录保留原始请求视角**，客户端看到的是原始 URL，实际转发目标通过 `remoteAddress`、映射规则和错误说明辅助判断。后续可在详情页增加“上游目标”独立字段。
- **插件 API v1 只读，Mock 决策独立走 MCP**，避免分析插件直接修改流量。MCP 服务采用本地 Streamable HTTP JSON-RPC，无状态且仅监听 `127.0.0.1`；暂不提供旧 SSE 长连接。
- **网络条件在代理字节流层模拟**，不修改系统网络配置。上传/下载分别维护延迟与带宽节奏；部分丢包通过重传延迟模拟，100% 丢包直接中断，避免破坏 TCP 字节完整性。

## 10. 迭代路线

| 阶段 | 状态 | 目标 |
| --- | --- | --- |
| P0 工程底座 | 已完成 | 模块化框架、HTTP 代理、CONNECT 隧道、插件宿主、基础工作台 |
| P1 代理主体 | 已完成 | HTTPS MITM、动态证书、持久连接、gzip 解压、应用与域名筛选、双栏检查器、系统代理、WebSocket 字节转发、重放与 SSL 绕过 |
| P2 映射联调 | 已完成 | Map Local、Map Remote、规则持久化、优先级管理、Host 保留、映射徽标、HAR 与插件元数据 |
| P2.1 手机抓包 | 已完成 | 局域网监听开关、Mac IPv4 地址发现、本机与局域网地址分离、配置持久化、iOS 与 Android 证书指引 |
| P2.2 证书门户 | 已完成 | 内置局域网 IP:端口 `/ssl` 证书安装页（兼容 `packetlens.local`）、iOS 描述文件、Android CA、二维码、代理集成测试 |
| P2.3 MCP 抓包开放与 Mock | 已完成 | 本地 Streamable HTTP MCP、抓包规则筛选、详情读取、request.txt/response.txt 双文件导出、MCP Resources、参数路由、case 策略、组合场景与持久化 |
| P2.4 网络条件 | 已完成 | 100% 丢包/弱网/2G/3G/4G/Wi-Fi 预设、自定义带宽延迟丢包、主机或全局匹配、单规则激活、HTTP/HTTPS/WebSocket/隧道节流 |
| P3 深度协议 | 计划 | HTTP/2、WebSocket 帧解析、TLS 1.3、SQLite 持久化、大流量落盘 |
| P4 工具栏与脚本 | 计划 | 断点、请求改写、模板化脚本响应、黑白名单、脚本系统 |
| P5 团队协作 | 计划 | 可版本化规则包、远程设备代理、自动化测试脚本、CLI 导出 |

## 11. 验证策略

- 单元测试覆盖 HTTP 解析、Chunked、gzip 解压、筛选、HAR、插件协议、SSL 绕过匹配和映射模式匹配。
- 映射单元测试覆盖通配符、精确匹配、方法和子路径、主机大小写、尾斜杠、规则优先级、工具开关、持久化、纯文件与 HTTP 消息文件、Chunked、LF 换行、目录索引、路径穿越、符号链接逃逸和插件快照元数据。
- 本地集成测试覆盖普通 HTTP 转发、CONNECT 隧道、真实 TLS 源站 MITM、两条 HTTPS 请求连接复用、WebSocket 字节转发、HTTP Map Local、HTTPS Map Local、HTTP Map Remote 和 Host Header 保留。
- 本地集成测试补充 `localhost` 多地址连接回退，以及局域网监听模式下不安装证书即可转发并捕获明文 HTTP 请求。
- 可选网络集成测试使用 `curl` 经 PacketLens 访问 `https://example.com`，验证真实上游证书链与 MITM 端到端链路。
- 打包验证包含 Release 构建、`.app` 结构、ad-hoc 签名、Info.plist 校验和启动冒烟测试。
- 生命周期验证覆盖启动后自动开始抓包、关闭主窗口退出、`SIGTERM` 清理以及退出后监听端口释放。
- 单元测试补充监听地址派生、`0.0.0.0` 向 `127.0.0.1` 的本机地址转换、配置持久化兼容和局域网 IPv4 地址过滤。
- 单元测试补充固定 URL 路径树、FlowStore 端点与路径前缀过滤、CaptureFlow 端点/路径键派生、JSON/Form 结构化解析和 TreeView 过滤。
- JSON 代码视图测试覆盖嵌套折叠分析、折叠选区复制完整内容、字符串内括号与转义引号、折叠摘要压缩和截断、JSON 格式化与 URI 斜杠保留、大小写不敏感搜索、匹配序号与循环跳转、按行分析字段 JSONPath（对象嵌套、数组下标、特殊 Key 引号与转义）。
- cURL 测试覆盖 POST 表单正文、请求头顺序、单引号转义、多行续行符、`--data-raw`、`--data-binary` 移除、`--proxy`、GET 无方法改写和截断/二进制正文提示。
- 侧栏域名/IP 筛选测试覆盖域名大小写、IPv4/IPv6、端口、完整 URL 输入、置顶项和空结果。
- MCP 抓包测试覆盖规则组合筛选、排序分页、详情读取、统计聚合、双文件导出、单条/多条目录结构、序号日期与路径文件夹、无响应占位、Embedded Resources、resources/list、resources/read 和真实 HTTP JSON-RPC 调用。
- MCP Mock 测试覆盖参数开关新旧 case、循环切换与预览不推进游标、嵌套 JSON/Header 条件、组合场景覆盖、代理无上游返回、MCP 工具服务和真实 HTTP JSON-RPC `initialize` / `tools/list` / `tools/call` 链路。
- 网络条件测试覆盖 3G 参考预设值、主机/端口与全局匹配、无通配符校验、配置持久化、节流器延迟/带宽、代理双向限速和 100% 丢包失败场景。
- 界面验证使用离屏 SwiftUI 渲染生成工作台、映射界面和局域网设置界面图，检查布局、规则状态、地址复制和编辑器预览。
- 嵌套 sheet 位置恢复使用独立 AppKit/SwiftUI 复现链路验证，关闭子弹窗后主窗口与父弹窗垂直位移均为 0。
