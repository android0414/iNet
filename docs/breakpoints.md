# PacketLens 断点规则与撰写（编辑并重复）

iNet 提供「撰写」请求编辑器和断点能力：

- **编辑并重复（撰写）**：在流量列表右键选择「编辑并重复…」，或双击请求后在撰写窗口编辑方法、URL、Header、Query、Body、Form、Raw，然后发送并查看响应。
- **断点规则**：在「工具 → 断点规则…」（`⌘⇧B`）或 URL 右键菜单「设置断点…」中配置规则，选择在 Request 阶段、Response 阶段或两处同时暂停。
- **断点窗口**：命中断点后自动弹出独立窗口（可与断点规则管理器同时打开），可同时查看多个等待中的断点，编辑请求或响应后选择 Continue、Abort、Execute；当所有断点都处理完成后窗口会自动关闭。

## 1. 断点规则

规则字段：

| 字段 | 说明 |
| --- | --- |
| 名称 | 规则显示名称 |
| 启用 | 是否参与匹配 |
| 方法 | `ANY` 或指定 HTTP 方法 |
| 匹配规则 | 主机名、`主机/路径` 或通配符（`*`、`?`） |
| 匹配方式 | 「使用通配符」或「精确匹配」 |
| 包含此 URL 的所有子路径 | 路径前缀匹配的开关 |
| Request | 在请求发往上游之前暂停 |
| Response | 在上游响应返回给客户端之前暂停 |

匹配语义与 Map Local / Map Remote 一致：自上向下匹配，第一条启用且包含至少一个断点阶段的规则生效；规则匹配主机/路径时会自动忽略查询参数，因此 `api.example.com/v1/items` 可以命中带查询字符串的真实请求。

规则保存在：

```
~/Library/Application Support/PacketLens/Breakpoints/breakpoints.json
```

## 2. 断点窗口

窗口顶部为断点列表（ID / URL / 客户端 / 方法 / 状态 / 响应 / 时间 / 持续时间 / Request / Response 大小），下方为当前选中请求的编辑器：

- **Request 阶段**：可编辑方法、URL、Header、Query、Body、Form、Raw。
- **Response 阶段**：左侧只读展示请求，右侧可编辑响应的 Header、Body、Raw（Raw 中修改状态行可以调整状态码）。
- 底部操作栏：`Continue ⌘.`、`Abort ⌘\`、`Execute ⌘↩`。
- Response 断点同时覆盖上游响应以及 Mock、Map Local 产生的本地响应，命中断点时会先暂停在响应阶段，确认后再写回客户端。

## 3. 断点动作语义

| 动作 | Request 阶段 | Response 阶段 |
| --- | --- | --- |
| Continue | 应用请求修改后继续；若同一规则开启了 Response 断点，会在响应到达时再次暂停，可修改响应后继续 | 应用响应修改并直接完成 |
| Execute | 应用请求修改后直接执行完成，**跳过 Response 断点**，不再暂停修改响应 | 应用响应修改并直接完成 |
| Abort | 中止请求，向客户端返回 `502 Bad Gateway`，流量标记为失败 | 中止响应，向客户端返回 `502 Bad Gateway`，流量标记为失败 |

## 4. 撰写窗口（编辑并重复）

- 顶部：方法选择器 + URL 输入框。
- 左侧 Request：`Header`、`Query`、`Body`、`Form`、`Raw` 五个页签。
  - Header / Query / Form 为可编辑键值表，支持新增（在末尾「新 Key… / 新 Value…」行直接输入）、删除。
  - 编辑 Query 会同步改写 URL 查询串；编辑 Form 会同步改写 `application/x-www-form-urlencoded` 请求体。
  - Body 为带行号的文本编辑器，实时显示 JSON / Form / 文本状态。
  - Raw 为完整 HTTP 请求报文（请求行 + Header + 空行 + Body），可直接编辑，校验通过后自动同步到其它页签。
- 右侧 Response：发送后展示状态码、耗时、大小，以及 `Header`、`Body`、`Raw` 页签。
- 底部：`模板` 菜单（空白 GET、POST JSON、POST 表单、GraphQL、恢复原始请求）和 `发送 ⌘↩`。
- 发布时若抓包正在运行，请求会通过本地代理发送并生成新的抓包记录；抓包未启动时直接发送，仅在窗口内展示响应。
- 抓包进行中，编辑并重复发出的请求也会经过断点规则：命中规则时编辑器底部会提示「命中断点规则」，请求暂停在断点窗口后编辑器显示「请求已暂停在断点窗口」，处理完断点即可得到响应。命中 Map Local 或 Mock 时，Response 标题栏会标注响应来源。

## 5. 注意事项

- Response 断点需要先缓存完整响应正文，单条正文上限为 `max(maxRequestBodyBytes, 16 MB)`；超出上限会返回错误响应。
- 编辑 gzip / deflate 压缩正文时展示的是解压后的内容；修改正文时会自动移除 `Content-Encoding` 并重算 `Content-Length`，未修改时保持原始压缩字节。
- 停止抓包或关闭应用时，所有等待中的断点会以 Abort 释放，避免挂起。
