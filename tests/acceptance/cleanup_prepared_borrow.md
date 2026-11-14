# 显式导航距离场借用

`cleanup_prepared_borrow.gd` 验证显式准备的导航距离场在路线报价中的生命周期及返回内容。两侧都使用公共报价入口，参考侧禁用快速借用，执行普通图和距离计算。

每例从 `cleanup_structural_fields._input` 生成的合法事实独立恢复。清洁派工的排序、实地操作位与任务归属由 `PERF-17` 验证。

| 选择器 | 独立业务与边界预期 |
| --- | --- |
| projection_refresh_and_scope_lifetime | 同 key 投影真实刷新共享 graph 后，标准类报价仍给出四格步行和相同完整结果；共享 graph 保持投影 geometry，证明未重新获取。96 边界拒绝，新 scope 不继承借用记录。 |
| custom_forward_fallback | 已准备 native field 后，自定义 forward_distance 仍实际被调用，其 custom_forward 失败 schema 保留。 |
| witness_floor_path | 使用当前完整楼层掩码和权限生成 reverse field，安装后调用原 travel_distance(witness=true)。人物仍在 1F，返回两格路径必须为 2F `[41,80]→[42,80]`；零距离返回空路径。 |

入口为 `res://tests/acceptance/cleanup_prepared_borrow_runner.gd`。传入输出 JSON 路径与一个或多个表中编号，只生成选例需要的前置状态。
