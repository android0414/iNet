# iNet 历史版本归档

本目录按版本号归档 iNet 的历史安装包，目录名即发布版本号，目录内放置对应版本的 DMG 安装包。

```text
releases/
├── 0.3.50/
│   └── iNet-0.3.50.dmg
├── 0.3.49/
│   └── iNet-0.3.49.dmg
└── ...
```

## 版本列表

| 版本 | 安装包 | 说明 |
| --- | --- | --- |
| 0.3.50 | [iNet-0.3.50.dmg](0.3.50/iNet-0.3.50.dmg) | 当前版本；滚动条统一为随滚动显示的细样式（overlay + 9pt） |
| 0.3.49 | [iNet-0.3.49.dmg](0.3.49/iNet-0.3.49.dmg) | 收敛导入入口、工具栏清理按钮边距、LICENSE 与多语言 README |

## 约定

- 新版本发布时，`./scripts/package-dmg.sh` 会自动把 `dist/iNet-<version>.dmg` 复制到 `releases/<version>/iNet-<version>.dmg`。
- 仓库根目录的 `iNet-<version>.dmg` 为最新版本安装包，方便直接下载。
- 旧版本目录请保留，不要删除，便于回退与对比。
