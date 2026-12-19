# Kshift Layout Check — 内容层验证夹具

> 结论：`sandbox/layout-check/` 是基础视觉验收层的独立内容层验证夹具。它只消费 Slot 契约与静态填充数据，用于检查壳层断点、长文案截断、折叠态对齐和基础主题切换；不绑定业务 Coding，也不反向导入产品代码或 Demo 私有样式。

## 1. 定位与职责

### 负责

- 为 Demo 的 Slot 提供静态内容层填充数据。
- 验证壳层在 `desktop / compact / mobile` 三个核心断点下的空间拓扑。
- 验证长文案的单行截断、多行 clamp 与不撑破壳层。
- 验证侧边栏折叠、分组折叠态与抽屉开合的对齐表现。
- 验证 light / dark 基础主题切换。
- 提供可对照的壳层截图基线与校验结果。

### 不负责

- 组件内部状态机（Initial / Loading / Empty / Error / NoPermission / PartialData 的业务实现）。
- 真实数据绑定、接口联调、埋点上报与权限逻辑。
- 正式 Design Token、组件库封装、ARIA 键盘导航与生产交互。
- 产品视觉定稿；视觉稿与最终 Design Token 由 UI 设计另行交付。

## 2. 运行方式

在仓库根目录启动静态服务器：

```bash
python3 -m http.server 8766 --bind 127.0.0.1
```

打开：

```text
http://127.0.0.1:8766/sandbox/layout-check/
```

夹具需要 HTTP 服务读取 `fixture-data.json`；直接以 `file://` 打开会显示加载失败提示。

GitHub Pages 公网入口：<https://nea541.github.io/Kshift/sandbox/layout-check/>。

关联文档：

- Demo 边界契约：[docs/design/interaction-demo.md](../../docs/design/interaction-demo.md)
- HTML 结构骨架：[docs/design/kshift-interaction-demo.html](../../docs/design/kshift-interaction-demo.html)

## 3. 静态填充与对照数据

`fixture-data.json` 是唯一静态内容源，包含：

- `contract.slotNames`：夹具消费的 27 个 Slot 名称。
- `staticFill`：工作区、导航、标题、任务列表、抽屉字段与 Bottom Nav 的静态填充内容。
- `long*` 字段：长标题、长负责人、长描述等压力文本。
- `viewports`：`desktop / compact / mobile` 三个核心断点。
- `themes`：`light / dark` 基础主题变量。
- `baselines`：四组壳层截图基线配置。

夹具只允许依赖 `fixture-data.json` 与自身静态文件，禁止引用 `Sources/`、`Apps/`、`crates/`、`KshiftCore`、`KshiftUI` 或远程资源。

## 4. 壳层截图基线

壳层基线只截取 fixture shell，不包括页面级控制区和状态摘要；它们用于壳层对照，不替代 UI 视觉稿。

| Baseline | 配置 | 文件 |
| --- | --- | --- |
| Desktop · Light | desktop / light / sidebar expanded / drawer open / standard | [desktop-light.png](baselines/desktop-light.png) |
| Desktop · Dark | desktop / dark / sidebar expanded / drawer open / standard | [desktop-dark.png](baselines/desktop-dark.png) |
| Compact · Collapsed | compact / light / sidebar collapsed / drawer closed / standard | [compact-collapsed.png](baselines/compact-collapsed.png) |
| Mobile · Long Content | mobile / light / sidebar collapsed / drawer open / long | [mobile-long-content.png](baselines/mobile-long-content.png) |

镜像摘要与像素尺寸见 [baselines/manifest.json](baselines/manifest.json)。

![Desktop light baseline](baselines/desktop-light.png)

![Desktop dark baseline](baselines/desktop-dark.png)

![Compact collapsed baseline](baselines/compact-collapsed.png)

![Mobile long-content baseline](baselines/mobile-long-content.png)

## 5. 夹具检查项

页面顶部显示六类检查结果，并暴露 `window.__kshiftLayoutCheck`：

| 检查 | 说明 |
| --- | --- |
| `slots` | `contract.slotNames` 是否全部存在且非空静态填充 |
| `overflow` | 文档与 fixture shell 是否无横向溢出 |
| `truncation` | 单行 `.fixture-truncate` 与多行 `.fixture-clamp*` 是否受控 |
| `collapsed alignment` | 折叠侧栏图标中心、折叠分组体隐藏、分组头对齐 |
| `theme` | `--fixture-bg / --fixture-surface / --fixture-text` 是否随 light / dark 切换 |
| `breakpoint` | 当前 viewport 是否符合 shell 最大宽度约束 |

支持 `?viewport=desktop|compact|mobile&theme=light|dark&sidebar=expanded|collapsed&drawer=open|closed&dataset=standard|long` 复现配置。

## 6. 本地校验

```bash
python3 sandbox/layout-check/verify.py
```

`verify.py` 校验：

- 夹具 27 个 Slot 全部存在于 Demo 契约。
- fixture HTML 的 `data-slot` 与 `contract.slotNames` 完全一致，且无重复 `id`。
- 夹具不含业务代码路径、远程资源或 Demo 私有样式反向引用。
- 四个基线文件存在、PNG 尺寸与 `manifest.json` 一致、SHA-256 一致。
- 覆盖 desktop / compact / mobile、light / dark、expanded / collapsed 与 long-content。

## 7. 版本隔离与治理

- **开发版本**：`sandbox/layout-check` 与当前 `docs/design/interaction-demo.html` 共同对应契约草案；允许槽位预留与未落地状态占位。
- **线上稳定版本**：以已发布契约的归档快照为冻结基线，禁止引入未评审变更。
- **映射规则**：开发版本对照当前契约草案；线上稳定版本对照归档快照，不把线上快照反写到开发夹具。
- **隔离规则**：夹具层禁止反向导入业务代码，禁止复用 Demo 私有样式，禁止直接复制到业务工程。
- **变更同步**：交互变更先更新契约说明；壳层调整同步更新夹具；版本升级同步冻结快照；视觉变更仍只走 UI 设计稿与 Design Token 通道。
