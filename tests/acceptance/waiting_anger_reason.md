# 自然平静的座位理由读取

患者体验通过 `HospitalWaitingLife.has_positive_seat_reason` 判断自然平静时的座位理由。候诊服务核对合法座位和实际使用权，存在正权重理由时应用额外平静值。完整候诊摘要继续供界面显示。

这不是玩法修正。`docs/design/08-hospital-life.md` §2 写的是“坐上满足偏好的兼容座位额外减0.5”，当前实现实际用性格理由，而非物种 `_preferred`。两者不等价。本次有意保留既有消费结果；该差异须另按设计处理，不能用本次兼容性断言替代设计依据。

| 选择器 | 覆盖与边界 |
| --- | --- |
| ANGER-SEAT-MATRIX | 10 种性格与 11 条件，覆盖八项理由、全部否、安抚椅低于阈值及已领取。SeatObservations 隔离环境输入，实际报价与邻居计算由候诊服务执行。核对完整摘要、独立推导的怒气和自然平静来源累计。 |
| ANGER-SEAT-BOUNDARIES | 无就诊、无座、未坐、生活需求、设施删除、非公共设施、改建阻挡；失效标记保持原公共椅报价结果。删除/失效所有权等诊断输入明确不声称是合法流程。 |
| ANGER-SEAT-LIVE | 原生环境/空间/候诊服务，真实派工、移动和开工产生噪声，真实暂停后恢复；安静→施工→暂停→恢复存档的布尔值为 true/false/true/true，噪声 0/15/0/0，环境值 43/28/43/43。已坐输入只用于观察，不宣称覆盖入座到场。 |
| ANGER-SEAT-FRIENDS | 朋友闲等、实际独行、实际同行队列（从者没有独立 moves）、实际乘梯，以及活动中恢复；原邻居资格不变，观察不改世界。 |

`ANGER-SEAT-MATRIX-CHAIRS` 及 `ANGER-SEAT-FRIENDS-OWNERS` 只选择相应前置输入修复后需重跑的子组。记录各次结果并按明确子组复用通过证据，不把失败的整组报告描述为通过。

相关旧回归只选 STAFF-30（完整选座分数/顺序）、STAFF-32（噪声怒气分量）和 STAFF-42（完整邻居报价、真实占座变化及饮水）。它们不证明全院、渲染或实机性能。

入口：`--headless --path <repo> --script res://tests/acceptance/waiting_anger_reason_runner.gd -- <output.json> ANGER-SEAT-MATRIX ANGER-SEAT-BOUNDARIES ANGER-SEAT-LIVE ANGER-SEAT-FRIENDS`。运行时须与证据身份一致；本轮是 Godot 4.7.2，不能默认为系统 Godot 4.6.3。

局部性能固定为 160 人、100 次已坐静音罩椅的布尔读取，只测完整摘要与布尔 API，不是完整 tick 或座位选择。仍需邻居才能决定的输入会使用原查询，不宣称消除所有全员扫描，也不建立新动态索引。

## 公共地面与朋友资格

2026-11-12 的正确性修复按现行房间区域规格与设计08§17.4区分设施使用区和公共地面。朋友的公共属性读取 `public_point`，不要求落在某件设施的三格使用区。移动、同行从者、患者实际目的和家属生活任务仍排除闲等；院外和乘梯不读取不存在的楼面字段。

- ANGER-FRIEND-PUBLIC：保留 STAFF-42 原 wall 与 bucket_float_boundary 坐标、原两把椅子、真实路径和完整分数比较。直接记录两个公共点与空设施区映射；wall 的两椅友好条件分别 false/true，精确小数边界分别 true/false。
- ANGER-FRIEND-PURPOSE：私人医疗房点、无楼面字段的院外主体、实际患者取水、保持 waiting 阶段但实际使用生活设施的合法陪同。家属的服务按真实工作tick推进，生活所有者安全清理任务之后才恢复闲等；原完整事实文件只读。该家属用例复用水查询专项的已接纳陪同计算前提，不证明入院或回病房。

后一选择器额外传 `--family-input=<原qualified轮次的r1.json.final.bin>`，记录内容指纹与原始哈希。现有 ANGER-SEAT-FRIENDS-OWNERS 继续通过真实移动覆盖同行与乘梯。独立全量oracle从原目的事实及房间公共地面读取资格，不调用生产的闲等朋友判定或邻居索引；完整候选、评分和原正负路径断言保留。

ANGER-FRIEND-OUTSIDE 只执行院外输入边界，供该前提变化后的独立复验；不重复已验证的家属工时和安全收尾。
