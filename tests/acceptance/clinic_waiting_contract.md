# 诊室候诊范围正确性专项


依据：`docs/specs/26-11/2026-11-10-rooms-areas-guidance.md` §7.3～7.4、`docs/design/08-hospital-life.md` §候诊与生活需求、`docs/design/04-technical.md` 候诊与通行合同。候诊椅与站位属于安排诊室同层门外六格内的合法公共空间；墙、门、完整身体、当前占用、临床队序和实际到场规则保持。

## 控制与独立预期

`clinic_waiting_scope_original.gd` 独立计算完整房门报价、逐点资格和四邻通行。当前候诊范围可借用已经加载的路线图；没有路线图时直接核对局部点和边。

候选与控制使用独立 `HospitalSpace`，完整比较返回值及数值类型、全部点的插入顺序、热结果与世界/RNG只读。普通矩形房间另由固定几何独立计算完整六格点集，核对原门旁 seed 顺序、正好六格包含、七格排除及诊室内点排除。房间外单格 FUR17 输入独立预期为以患者点 `(44,81)` 为中心的 13×13 方形，去掉设施实体 `(44,80)`，共 168 个连通点；该分支保留其原计算语义，不将它推广为临床目的地新规则。

所有输入从被测计算之前开始。大小身体由当前内容定义；门由真实建造命令创建；门预约由生产 `_reserve_doors` 取得。计算用例不冒充已经移动、实际到场或已经完成服务。

## 入口

通过 `clinic_waiting_contract_runner.gd` 选择对应计算边界：

```text
--script res://tests/acceptance/clinic_waiting_contract_runner.gd -- <绝对结果路径.json> normal,outside,fractional,large,door_margin,walls,reservation,source_changes,public_kind,public_batch
```

独立 selector 不占用已预留的 `PERF-19`，不修改通用注册。每个 selector 只构造自己的前提。

| selector | 覆盖 |
| --- | --- |
| `normal` | 普通房门、完整点集、六格和七格边界。已有楼层路线图和冷启动的局部范围一致，冷启动查询无需生成路线图。同室设施共用同一范围。 |
| `outside` | 没有 room_id 的合法设施、独立 168 点预期、患者点 seed、原方形界限。 |
| `fractional` | 分数起点不改变范围；最近点等距按坐标选择，安全与完整可达判断仍执行。 |
| `large` | S53 三格身体、门展开和完整外侧身体；六格候选原点可达，七格仍排除。 |
| `door_margin` | S01 身高 4.8m，4.8m 楼层能容身体却不能满足 0.1m 门余量；4.9m 后完整恢复。 |
| `walls` | 两端节点合法但过墙边非法、严格墙端接触、门洞部分切入。 |
| `reservation` | 真实扩门预约前后，原拥有者与完整预约事实保持，查询结果与原控制一致。 |
| `source_changes` | 同世界编辑、恢复；相同 revision 下完整 facts 替换后读取当前来源。 |
| `public_kind` | 预热原 RoomUse 候选索引后，不 touch 几何只改邻室用途；新的 scope 使用相同旧索引，仍按当前 `public_point` 二次过滤。 |
| `public_batch` | 非空批次准备一次公共区域。逐点核对顺序、重复点、反序、95/96 边界、不同楼层、当前房间用途和完整 facts 替换。 |

`public_batch` 验证 `HospitalRoomUse.public_points` 的当前公共属性、点顺序和坐标边界。

原 scope 缓存没有因为任意裸 `room.kind` 写入而自动失效的合同。本专项保留该边界：`public_kind` 创建新 scope 触发真实 `_build`，保留同一空间服务的旧 `waiting_cells` 索引，专门证明第二次实时公共空间判断不能删除。它没有新增全 scope 失效规则，也不把缓存索引变成新的事实来源。

## 相关实际交接

- `GUIDE-04`：同层目的房间资格、六格共享椅与远椅排除。
- `SPACE-50`：完整合法座椅候选不能因 30 秒到达时间被删除，时间只按原公式影响评分。此例用于确认原完整候选合同，不把范围点数减少作为优化。
- `GUIDE-01`：真实导诊、六秒工作、实际走到诊室；`GUIDE-07`：生活需求后真实返回原诊室，原目的地失效时保留就诊票并重新处理。
- 范围或位置变化出现实际排队/到场时钟疑点时，再选择 `GUIDE-06`、`GUIDE-10`。单个计算边界不重复执行完整临床过程。

专项没有性能计时或基准循环。局部工作量、完整慢步和固定负载性能另行记录，不以这些计算断言代替完整性能验收。
