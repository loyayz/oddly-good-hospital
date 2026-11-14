# 导诊目的地重复检查边界

依据：`docs/specs/26-11/2026-11-10-rooms-areas-guidance.md` §7.3～7.4、§9；原房间目的地、真实到场、失效后重新导诊和已提交临床预约边界。

到达或途径无法继续时，队列的到场交接核对当前目的地。已经到场的患者在临床叫号入口核对目标。已有接待预约由临床继续推进。行程中保留原移动请求。

本专项从当前操作之前的合法输入开始，不补写临床预约、已完成工作或成功入住；完整移动、服务工时和结算继续由所选 GUIDE/CLIN 流程覆盖。计数只用于确认重复检查消除，不记录耗时或宣称性能达标。

可独立选择：

- `GUIDE-DESTINATION-ONE-CHECK` 覆盖一次当前目标检查、原票保留与在途移动所有权。
- `GUIDE-READY-CURRENT-CHECK` 覆盖已经到场后的当前目标检查。
- `GUIDE-DESTINATION-INVALID-PREPARE` 覆盖合法关闭编辑后，在交接点重新核对目的地并复位。
- `GUIDE-DESTINATION-INVALID-WRAPPER`：独立 `_approach_destination()` 入口不能绕过原检查。
- `GUIDE-ORIGINAL-PLAN-WRAPPER`：原医生的方案目的地分支仍调用原 wrapper 检查。
- `GUIDE-COMMITTED-PREPARE-BOUNDARY` 由实际临床派工产生接待预约，患者在赴约途中保留预约和移动归属。

所有目标检查均委托真实目的地查询，核实其完整世界事实和随机流不变。输入和结束状态校验、调用栈关闭、票号和所有权结果分别断言。

运行形式：

```sh
godot --headless --path . --script res://tests/acceptance/guidance_destination_check_runner.gd -- <result.json> --case=GUIDE-DESTINATION-ONE-CHECK --case=GUIDE-READY-CURRENT-CHECK
```

