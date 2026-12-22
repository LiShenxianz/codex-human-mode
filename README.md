# Codex「说人话」极简优化套件（面向 GPT-6.3 Astra）

> **一句话核心原理：想多深，交给任务难度；说多长，交给能不能听懂。**
> **只治一个痛点**：通过顶层开启 `model_verbosity = "medium"` + 无损注入一段纯「沟通与提问」规则，彻底治好 Codex 在高思考档下容易出现的**电报体、名词堆砌、法务合同式弹窗**问题。
> **无损安装，绝不覆盖你原本的 `AGENTS.md` 规则，不习惯随时一键还原。**

---

## 为什么只放“讲人话”这一块？

- 每个人的编码规范、权限习惯、预览习惯都不一样，强行替换别人的 `AGENTS.md` 反而添乱。
- 本仓库的 [AGENTS.md](./AGENTS.md) **只包含“平时怎么跟我说 / 什么时候给技术细节 / 需要我拍板时怎么问”三小节**（约 1,280 字，全自然中文），不绑定代码、剪辑、数据或任何特定行业，并声明如项目或下文有更具体规则时自动让位。
- 一键脚本采用**无损块级注入与精准卸载**（`<!-- codex-human-mode:start --> ... <!-- codex-human-mode:end -->`）：安装、升级和 `--uninstall` 卸载都会完整保留你原本以及后续新增的 `AGENTS.md` 规则与 `config.toml` 配置，同时永久留存首次安装前的 `INITIAL` 备份快照。

---

## 底层为什么有效？（实测发现）

1. **物理压缩锁**：实测本机缓存的 Codex 全系模型（含 `gpt-6.3-astra`）均支持 `verbosity`，但出厂默认全部锁定为 `low`。当你开启高思考档（`high` / `xhigh` / `max`）却没改 `model_verbosity` 时，模型脑中推演极深、出口却被压在极简预算，物理上必然挤成难懂的电报体。
2. **弹窗与过程播报漏管**：官方底层写作规范主要管“最终回复”，但交互提问弹窗（仅有 `title` 与 `options` 字段）容易被塞成 150 字安全免责声明；本模块显式覆盖最终回复、过程播报和弹窗选项。
3. **指令镜像效应**：模型会直接模仿 `AGENTS.md` 本身的语言风格——用四字黑话写规则，它就会回你浓缩腔。本套件通篇用真人搭档的自然中文书写，不设机械字数上限，不硬编码私有工具名。

---

## 快速安装（推荐：直接把链接丢给 Codex 自己装）

> 适用对象：本地 **Codex Desktop** 与 **Codex CLI**（macOS / Linux / Windows）。

### 方法一：零门槛懒人装法（小白直接抄这句）
直接复制本仓库链接，发给你的 Codex，顺手附上一句：
```text
帮我按这个仓库的 README 安装 Codex 说人话套件（https://github.com/LiShenxianz/codex-human-mode），用一键脚本无损安装，装完做一下自检。
```
等它跑完，**彻底重启 Codex 并新开一个空白对话**即可生效。

### 方法二：终端一键安装（10 秒搞定，无损注入、随时还原）

#### macOS / Linux
```bash
git clone https://github.com/LiShenxianz/codex-human-mode.git
cd codex-human-mode
chmod +x install.sh
./install.sh
```

#### Windows（PowerShell）
```powershell
git clone https://github.com/LiShenxianz/codex-human-mode.git
cd codex-human-mode
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

### 一键还原（后悔药）
- macOS / Linux：`./install.sh --uninstall`
- Windows：`powershell -ExecutionPolicy Bypass -File .\install.ps1 -Uninstall`
- 懒人还原：直接对 Codex 说“帮我运行 `codex-human-mode` 的卸载命令还原回原来的配置”。

> **⚠️ 重要提醒**：安装完成后请**彻底重启 Codex 客户端（或重开终端）并新建空白对话**再测。老对话带有强烈的前文电报体模仿惯性，无法反映新配置效果。

---

## 手动安装（不想跑脚本也可以 2 步搞定）

1. 打开 `~/.codex/config.toml`（Windows 为 `%USERPROFILE%\.codex\config.toml`），在**文件最顶部（所有 `[...]` 节头之前）**新增一行：
   ```toml
   model_verbosity = "medium"
   ```
   > ⚠️ **头号避坑**：千万不要粘在文件最底部的 `[plugins...]` 或 `[desktop]` 节头下面，否则会被 TOML 吞进子表导致静默失效！
2. 打开 `~/.codex/AGENTS.md`（没有就新建一个），把本仓库 [AGENTS.md](./AGENTS.md) 里的内容粘贴到最前面（保留你原本的其他规则即可）。

---

## 2×2 隔离实测结果（`gpt-6.3-astra`，`high` 思考档，5 大跨领域任务共 20 次运行）

| 实测维度 | A（`low` + 无规则） | B（`medium` + 无规则） | C（`low` + 规则） | **D（`medium` + 规则）** |
|---|---:|---:|---:|---:|
| **重型发版验收（6 项精确证据保真）** | 4/6（丢接口与配置名） | 5/6（丢配置名） | 6/6 | **6/6 + 精确溯源** |
| **高危系统变更决策提问** | 无交互选项 | 选项缺推荐与后果说明 | 偏紧缩 | **推荐置顶、直说后果、风险透明** |
| **180 字轻松老用户公告（纯文案豁免）** | 259 tok | 328 tok | 318 tok | **98 tok（最省 Token、零汇报腔）** |
| **5 题平均输出 Token / 耗时** | 737 tok / 63.3s | 1,088 tok / 70.9s | 934 tok / 67.2s | **1,178 tok / 72.0s** |

> **成本透明**：开启 `model_verbosity = "medium"` 会用少量额外输出 Token（约 +440 output tokens/题）换取显著可读性与证据完整度。跑无人值守批量脚本想极致省额度时，可随时用命令行临时切回：`codex exec -c model_verbosity="low" ...`。

---

## 使用边界与常见问题

- **生效范围**：仅作用于本地 Codex Desktop / CLI；项目根目录下的 `AGENTS.md` 或同级 `AGENTS.override.md` 优先级更高。
- **两类弹窗的区别**：本规则控制的是**模型主动填写的提问弹窗和选项**；客户端原生硬编码的系统安全审批框文案不受提示词控制。
- **关于 `personality`**：在当前实测的 `gpt-6.3-astra` 缓存版本中，底层模板不含 `{{ personality }}` 占位符，因此不必折腾 `personality`，也**不建议**改为 `friendly`。
- **合理预期**：在配置生效的前提下，它能大幅提升中文自然度、弹窗清晰度与证据完整度，但不能替代系统权限边界、人工授权和最终验收。
