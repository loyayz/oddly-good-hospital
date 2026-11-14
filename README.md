# 怪好的医院 · Oddly Good Hospital

面向Windows与Linux x86_64的单人离线轻松医院建造经营游戏。Linux支持范围与当前验证状态见`tools/linux/README.md`。完整设计、内容与数值位于`docs/design`和`docs/data`；本地阅读页可按需生成至`docs/product-design.html`。

## 构建与运行

```powershell
pwsh -NoProfile -File tools/build-game.ps1
```

默认使用`C:/programs/godot/Godot_v4.7.2-stable_win64_console.exe`，生成`.build/stage28/product`中的Windows Release程序、独立pck、平台库、许可证和`build-identity.json`。这些文件共同构成运行单元。构建检查发布内容并封存实际源码与各产物身份，功能专项测试单独执行。

正式内容由`tools/compile-content.py`从设计数据生成，运行时使用不可变注册表。内容字节核对入口：

```powershell
python -B -X utf8 tools/compile-content.py --check
```

固定导出模板、Blender、Zig和NSIS保存在`.cache/tools`，不是玩家依赖。居民、设备和道具源资产位于`art-source`，导出的GLB及中文字体位于`assets`。`tools/build-stage01.ps1`保留试验安装器构建。

运行`oddly-good-hospital.exe`后医院初始暂停，可用1×/2×/3×观察经营；界面支持保存、切院、切层、选择、跟随、缩放及100%/200%文字。医院资料位于引擎`user://`，通常为`%APPDATA%/oddly-good-hospital`，以独立UUID和追加完整SQLite提交区分医院。第二进程提示资料库占用，异常退出后由Windows释放句柄。

## Linux构建与验证

Linux原生实现与Windows共享业务绑定，平台边界使用条件编译；Linux不会改写Windows源文件来生成测试替身。构建入口、固定依赖及导出要求见`tools/linux/README.md`。原生库输出至`game/platform/linux/bin`，导出预设为`Linux x86_64 Release`。正式构建需要固定Godot 4.7.2和相同版本的Linux导出模板。

Linux资料目录遵循Godot的`user://`和XDG数据目录约定。独占锁使用实际文件句柄与`flock`；SQLite使用UTF-8路径。保存安全预检同时考虑宿主可用内存和可证明完整的cgroup层级限制。层级被命名空间遮蔽、不可读或格式无效时明确拒绝保存预算，不以宿主空闲内存冒充容器额度。

无窗口原生与功能测试不等于发行包、图形输出、完整性能或Windows实机验收。没有对应运行环境时必须单独列明这些缺口。

## 功能专项测试

[测试目录](tests/README.md)维护需求条款、业务前提、操作和明确预期。用例涵盖内核与资料、临床流程与家属、员工生活、运营、来客研究、空间改建及公共计算契约。

```powershell
pwsh -NoProfile -File tests/run-acceptance.ps1 -ListCases
pwsh -NoProfile -File tests/run-acceptance.ps1 -Case 'CORE-04,CLIN-06'
```

各专题的已注册用例均支持独立选择及跨专题组合，耗时前提按业务边界复用；完整功能库须显式使用 `-All`。回归范围和停止条件见 [AGENTS.md](AGENTS.md)。测试使用独立工程与唯一资料目录，记录实际源文件、引擎、命令、退出码及逐项结果。

## 本地性能验证

每轮按下表顺序使用同一冻结工程。人数为开场实际在院人数，采样期间照常到院、来访和离院。场景快照及 SHA-256 清单见 [固定医院输入](script_templates/hospitals.json)。

| 场景 | 开场员工 | 开场患者 | 楼层 | 布局与负载 |
|---|---:|---:|---:|---|
| 社区综合院 · 80 人 | 32 | 48 | 4 | 西侧入口通往四层综合临床区，短开场候诊队伍，保留专科和后勤岗位 |
| 分层换乘院 · 160 人 | 32 | 128 | 4 | 分层导诊与手术区，部分门诊患者从二、三层公共走廊出发 |
| 双区门诊院 · 320 人 | 64 | 256 | 6 | 五、六层设大门诊，一楼手术室南侧和朝病房的北侧各有一扇门 |
| 八层联合院 · 480 人 | 96 | 384 | 8 | 七、八层另设临床区，两部上区换乘梯，一层设装修工具台 |

四院开场包含不同就诊阶段的患者。尚未办理首次导诊的患者逐一从一楼大门实际入院，在入口按正常规则选定楼层和具体导诊台。开场保存他们实际走到的位置、在途行程及已有队序。已经办完导诊、持有检查或治疗安排以及住院的患者沿各自的就诊进度继续。

在已导入 Godot 4.7.2 工程并构建 Windows 原生库的工作区，使用 PowerShell 7 从仓库根执行本地计量入口。

```powershell
$round = "round-$(Get-Date -Format 'yyyyMMdd-HHmmss-fff')"
python -B -X utf8 perf-work/suite/run_suite.py $round
```

四院各串行进行一次正式测量，无渲染预热 1000 步、采样 6000 步。每院核对完整业务、命令、工作线程和选核，保存三个分位窗口、全部慢步及峰值与邻步的同输入回放。每轮的原始计时和报告位于 `perf-work/<轮次>/`，归档规则见 [AGENTS.md](AGENTS.md)。发行版的采集条件与判定口径见[性能验收标准](tools/performance/acceptance/README.md)。

## 设计阅读页

`docs/product-design.html` 是按需生成的本地阅读页，不纳入 Git 跟踪或提交。设计文档或导出器变化后，需要阅读时重新生成；检查模式可用于确认本地页面是否已更新。导出脚本及其固定依赖清单仍由仓库维护。

Bash 与 PowerShell 入口共用同一个 Python 导出器。先安装固定依赖：

```sh
python3 -m pip install -r docs/tools/requirements.txt
bash docs/tools/export-design.sh
bash docs/tools/export-design.sh --check
```

Windows 可将 `python3` 换为 `python`，并使用：

```powershell
python -m pip install -r docs/tools/requirements.txt
pwsh -NoProfile -File docs/tools/export-design.ps1
pwsh -NoProfile -File docs/tools/export-design.ps1 -Check
```

可用 `PYTHON` 环境变量选择虚拟环境解释器。Bash 接受可选输出路径，PowerShell 对应 `-OutputPath`；检查模式只比较内容，不覆盖旧文件。

导出器只生成阅读页和设计数据索引，不执行功能测试或设计验算。图片和JSON通过仓库内相对路径引用，不嵌入HTML；离线阅读时保留仓库目录结构，不单独移动HTML。
