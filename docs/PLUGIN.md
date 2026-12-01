# iA-Music 插件规范 v0.2

> 原则：宿主不内置任何第三方平台代码；一切外部能力由**用户安装的插件**提供。
> 插件 = 单文件 JS 脚本，运行在宿主内的 QuickJS 沙箱，只经能力桥访问受控资源。
> 本规范与具体平台无关——B站/YouTube/播客/网盘直链都只是 `source` 能力的实现者。
> 借鉴：Dify 插件（市场 + 清单）、Legado 书源（用户自备源）、Greasemonkey（单文件分发）。

## 0. 分层：什么与场景有关，什么无关

| 层 | 泛化性 | 说明 |
|---|---|---|
| 包格式（.plugin.js + manifest） | ✅ 完全泛化 | 任何功能的插件都长一个样 |
| 能力桥 `IA.*`（fetch/crypto/kv/log） | ✅ 完全泛化 | 沙箱内唯一的世界接口，与业务无关 |
| 注册表 / 市场 / 生命周期 / 安全模型 | ✅ 完全泛化 | 安装、启停、更新、凭据沙箱对一切插件一致 |
| **能力契约（capabilities）** | ⚙️ 按域定义 | 每类功能一个契约（§3）；宿主按契约调插件 |

**插件规范 ≠ 某个平台的接入规范。** 平台差异被压缩在"某个能力的一个插件实现"里；
同一能力可以有任意多个插件（多源共存、用户自选启用）。

## 1. 插件包格式

一个插件 = **一个 `.plugin.js` 文件**（本地导入、市场分发、更新替换都是这单个文件）。

文件头部（前 4KB 内）必须有一个 manifest 注释块，宿主**静态解析、不执行代码**即可读取：

```js
/*!
{
  "id": "com.example.demo",
  "name": "示例音频源",
  "version": "1.0.0",
  "api": 1,
  "capabilities": ["source"],
  "author": "someone",
  "homepage": "https://…",
  "notes": "扫码登录 + 站内搜索 + 音频流解析"
}
*/
// …插件代码…
```

| 字段 | 必填 | 说明 |
|---|---|---|
| `id` | ✓ | 全局唯一，反向域名风格（小写字母/数字/点/下划线/连字符）；安装/更新/凭据沙箱都按它隔离 |
| `name` | ✓ | 展示名 |
| `version` | ✓ | semver；更新判定 = 市场版本更高 且 sha256 不同 |
| `api` | ✓ | 宿主桥协议版本（本规范 = 1）；不匹配拒绝激活 |
| `capabilities` | ✓ | 声明的能力列表（§3）；宿主只激活**已知**能力 |
| `author` / `homepage` / `notes` |   | 展示用 |

## 2. 能力桥 `IA.*`（所有能力共用，与业务无关）

沙箱内**没有** `dart:io` / 文件系统 / 原生库。插件只能通过桥做四类事：

| 桥 | 签名 | 权限语义 |
|---|---|---|
| 网络 | `await IA.fetch({ url, method?, headers?, body? })` → `{ status, headers, body }`（body 为文本） | 访问外部网络；二进制流不进沙箱 |
| 加密 | `IA.md5(s)` / `IA.sha256(s)` / `IA.hmacSha256(key, s)` | 纯计算 |
| 凭据沙箱 | `await IA.kvGet(key)` / `await IA.kvSet(key, value)` | 每插件独立 KV 文件，**宿主不读取不展示** |
| 日志 | `IA.log(...)` | 诊断流（设置 · 诊断可查） |

实现约束：`fetch`/`kv` 为异步（Promise + 宿主回调完成）；`crypto` 为同步通道。
桥协议由 `api` 字段锁版本——新增桥面 = 提升 api 主版本，旧插件保持可运行。

## 3. 能力元模型（本规范泛化性的核心）

**能力（capability）= 一份有名有版本的函数契约**，不是某个平台的接入指南：

```
capability := {
  name:        "source"                  # 全局唯一，小写
  version:     1                         # 契约自身版本（与插件 api 版本独立演进）
  entries:     [ search, resolve, … ]    # 宿主可调用的全局 async 函数
  dataShapes:  { … }                     # 入参/出参的数据形状（JSON Schema 风格）
  permissions: [network, kv]             # 契约要求的最小桥权限
}
```

统一约定（**所有能力必须遵守**，宿主据此做通用包装）：

1. **入口全部是全局 async 函数**，参数与返回值皆 JSON 可序列化；返回 `undefined` 视为 `null`。
2. **错误协议**：抛错 → 宿主收到字符串消息；不重试语义由能力契约自行定义。
3. **列表分页**：返回多于一条的入口用 `{ items, cursor? }`；`cursor` 透传回下一页调用。
4. **凭据**：一律走 `IA.kv`，不进 manifest、不进日志；`auth` 系入口负责写沙箱。
5. **限速友好**：契约可声明 `rateHint`（建议间隔 ms），宿主队列据此节流。
6. **未知能力不激活也不报错**——插件可携带未来能力先行分发（诚实降级）。

### 3.1 能力族谱（按域扩展；宿主每实现一个，就点亮一行）

| 能力 | 职责 | 关键入口 | 状态 |
|---|---|---|---|
| `source` | **音频源**：登录态、URL 归属判定、搜索、解析音频直链、歌词 | `match` / `auth*` / `search` / `resolve` / `stream` / `lyrics` | **v0.2 已实现**（B站/YouTube/播客/网盘直链都是它的实现者） |
| `lyrics` | **歌词源**：按 元数据 → 歌词文本（与音频无关） | `search(title, artist, durMs)` | 预留 |
| `metadata` | **元数据补全源**：时长锚定/指纹线索 → 歌名歌手封面 | `match(clue)` | 预留（补全管线可插拔替换在线匹配链） |
| `playlist-import` | **歌单导入源**：清单 URL → 曲目列表（标题/歌手/线索） | `list(url, cursor)` | 预留 |
| `streaming` | **在线流播放源**：不经本地文件的流式播放会话 | `open(id) → session` | 预留 |

新增能力 = 在宿主注册新契约 + 对应域的接线（如 `metadata` 接补全管线），
**不改动**包格式、桥、注册表、市场——这是规范稳定性的边界。

**内置域插件（2026-11-30 起）**：处理管道的可扩展能力按同一纪律插件化，
但作为**编译期内置插件**存在——有 id/版本/契约/自检门（health 缓存
90s/30s），不进插件中心（插件页只列文件式外挂插件），用户无启停/卸载面：

| 插件 | 能力 | 覆盖的处理磁贴 | 自检对象 |
|---|---|---|---|
| `builtin.direct`（直链音频） | `source`（宿主内实现） | 提取 | 目标主机 HEAD 探活（按 host:port 分桶） |
| `builtin.recognize`（指纹识别） | `metadata` | 歌名/歌手/专辑/音轨 | AcoustID 服务可达；key 无效会话级禁用 |
| `builtin.lrclib`（歌词库） | `lyrics`+`metadata` | 歌词（+文字链识别底座） | lrclib.net 可达 |
| `builtin.cover`（封面库） | `cover` | 封面 | MusicBrainz 可达 |
| `builtin.yamnet`（向量计算） | `embedding` | 向量 | 模型文件就绪位（模型即资源，就绪即健康） |

歌名/歌手/专辑/音轨是**同一条识别链的四个产物**（拆开调度只会重复网络
往返），由 `builtin.recognize` 一个插件产出；8 个磁贴 ← 5 个内置插件。
外挂插件未来可替换内置实现（同契约面）。

### 3.2 `source` 契约（v1，全文）

```js
async function match(url)        // → { id } | null       URL 归属判定（宿主路由用；null=不归我）
async function authKind()        // → { kind: 'none'|'qr'|'cookie' }
async function authStart()       // qr → { qrUrl, lifetimeSec, hint? }；其余 → {}
async function authPoll()        // qr → { state: 'waiting'|'scanned'|'expired'|'success'|'error', message?, account? }
                                 //      成功时插件自行把凭据写入 IA.kv（宿主不经手凭据）
async function authImport(header)// cookie → { ok, message?, account? }
async function authStatus()      // → { loggedIn, account? }
async function authLogout()      // → {}
async function search(q, opts)   // → { items: [{ id, url, title, artist, durationSec }] }（url 为完整链接）
async function resolve(url)      // → { title, artist, durationSec, tracks: [{ id, title, artist }] }
                                 //      tracks=该链接可提取的全部子曲目（单曲目视频 → 一个条目；分P/合集 → 多条）
async function stream(id)        // → { url, ext, headers? }      音频直链 + 下载所需请求头
async function lyrics(id)        // → { synced?, plain? } | null
async function health()          // → { ok: bool }（可选）插件自检到目标站点的网络状态
```

- **网络自检（可选）**：`health()` 由插件自己探测目标站点的连通性
  （轻量 GET，status < 500 即视为可达）。宿主在 `match` / `search` /
  `resolve` / `stream` / `lyrics` 服务前询问，结果缓存（通过 90s /
  未通过 30s 后重测）；**不健康 → 宿主快速失败不提供服务**（报错进
  日志，不进 UI）。未定义 `health()` 的旧版插件不设门（向后兼容）。
- `id` 对宿主不透明：插件自定义（如 `BVxx|aid|cid|页码`），`resolve` 产出的 `tracks[].id`
  原样传回 `stream`/`lyrics`。
- **下载归宿主**：插件只给直链与请求头；二进制流不进沙箱。凭据归插件 KV。
- URL 归属：域名即可判归属（`b23.tv` 短链也算），解析失败由 `resolve` 诚实报错。

## 4. 生命周期与安装来源

- **默认安装**：官方音频源插件（B 站 / YouTube）作为**数据资产**随包分发（`plugins/*.plugin.js`，pubspec assets），启动时自动安装进注册表：未装→装；随包版本更高→覆盖升级（启用态与凭据沙箱保留）；用户卸载过的记入墓碑（settings 键 `plugins.default.uninstalled`），不再自动回装。
- **本地导入**：把 `.plugin.js` 放进应用插件目录（设置 · 插件 → 扫描导入）；或粘贴文件 URL 安装。
- **插件市场**：市场 = 一个**索引 JSON URL**（用户可配置，可指向自建仓库；宿主不内置默认市场、不点名平台）：

```json
{
  "api": 1,
  "name": "示例插件市场",
  "plugins": [
    { "id": "com.example.demo", "name": "示例音频源", "version": "1.0.0",
      "capabilities": ["source"], "file": "https://…/demo.plugin.js",
      "sha256": "…", "homepage": "…", "notes": "…" }
  ]
}
```

安装流程：下载文件 → 校验 `sha256`（索引提供时）→ 静态解析 manifest → 一致性校验 → 写入 `<pluginsDir>/<id>/main.js` → 注册表登记（默认启用）。

- **更新**：市场版本更高即提示；替换文件前校验新 manifest 的 `id` 不变。
- **卸载**：删除插件目录（含 KV 沙箱）+ 注销。**禁用**：仅停用，文件与凭据保留。

## 5. 存储布局

```
<applicationSupport>/plugins/
  registry.json              # 已装插件：manifest + enabled + installedAt + file
  market.json                # 最近一次市场索引缓存
  <id>/main.js               # 插件代码
  <id>/kv.json               # 该插件的凭据沙箱
```

## 6. 安全模型（诚实边界）

1. 沙箱 = QuickJS（无 dart:io / 无进程 / 无原生）；插件逃不出能力桥。
2. 能力按 manifest 声明收口；v0.2 全部能力默认授予（用户主动安装即信任），
   后续引入按 `permissions` 逐能力授权 UI（§3 的 permissions 字段已为它预留）。
3. 凭据只存在于插件自己的 KV，宿主 UI 不展示、不导出（沿用「凭据自知」）。
4. 市场索引不带签名也可用；提供 `sha256` 则安装时强校验。供应链责任在市场维护者，宿主诚实呈现来源。
5. 插件崩溃/超时（默认 30s/次调用）不影响宿主，异常进诊断流。
6. **宿主中立性**：宿主不含任何**编译态**平台代码（无平台协议/端点/凭据）；
   随包默认分发的官方音频源插件是**数据资产**（.plugin.js 文件）——可停用、可卸载、
   可整文件替换升级，协议漂移修插件即可、不必发版。不预设市场。

## 7. 宿主集成点（按能力接线，互不影响）

- `source` → 提取队列与站内搜索（`collect_service` 走 `SourcePluginPort` 调插件）。
- `metadata` → 补全管线（`EnrichmentService` 的在线匹配链可插拔）。
- `lyrics` / `playlist-import` / `streaming` → 各自域接线，随实现点亮。
- 收集页平台行按**已装且已启用**的对应能力插件枚举，不再硬编码平台。

## 8. 参考实现

`plugins/` 目录存放随包插件（也是桥协议的活文档）：
- `demo-source.plugin.js` —— 最小 `source` 插件：fetch 桥 + kv 沙箱 + crypto 签名演示。
- `bilibili.plugin.js` / `youtube.plugin.js` —— B 站（扫码登录 · wbi 签名 · DASH）与
  YouTube（InnerTube · Cookie 导入）。
- 开放音频源六件套：`jamendo.plugin.js`（CC 音乐，client_id 登录）、
  `internetarchive.plugin.js`（公有领域条目整取）、`audius.plugin.js`（去中心化平台）、
  `librivox.plugin.js`（公有领域有声书）、`podcast.plugin.js`（RSS 订阅）、
  `subsonic.plugin.js`（自托管曲库，凭据登录）。认证口径三形态齐活：
  none（IA/Audius/LibriVox/播客）、cookie 复用为凭据粘贴（Jamendo client_id、
  Subsonic 三行凭据，校验规则由插件 authImport 定义）、歌词统一回落 lrclib。

新能力落地时的最小验收 = 该能力契约条目的入口函数能被宿主按 §3 统一约定调用成功。
