# 当前聘用事实专项

所有当前Staff保存真实hired_tick。该字段由Factory、正式招聘或正式救援创建，不由Finance首次绑定推断历史时刻。其整数类型及0到当前sim_tick范围与现有财务保存约束一致。Factory尚未绑定服务时可以未持wage_remainder/wage_settled_tick；首次绑定仍正常初始化这些当前累计状态。

入口finance_current_hire_runner.gd支持--case=FINANCE-CURRENT-01、02、03、04及--output=绝对路径。没有选择器只执行本专项四项，未知项在执行前拒绝。

| 选择器 | 实际边界及预期 |
| --- | --- |
| FINANCE-CURRENT-01 | 当前Factory空院/预设原始世界合法、原聘用时刻为0；正常首次工资绑定与完整DTO恢复保持原时刻，不强制把首次绑定字段放进Factory |
| FINANCE-CURRENT-02 | 关闭新接诊后执行两个完整普通模拟步；在实际非零sim_tick读取标准招聘卡并正式录用，记录本次tick及原报价付款；重复命令和冷恢复不再录用或改时刻 |
| FINANCE-CURRENT-03 | 合法现金2500且缺全部基础临床岗位的操作前边界；执行两个完整普通步后正式救援，实际补两医生一护士，三人都记录本次tick并正常计薪；原borrowed库存缺used仍合法，不发现金；重复命令和恢复保持原事实 |
| FINANCE-CURRENT-04 | 未绑定服务的当前Factory前提独立复制，分别删聘用时刻或改成错误类型/负数/未来/小数；完整世界校验只读拒绝，不能补0或默认消失 |

非零时刻由真实HospitalSimulation.step逐步到达，不直接改sim_tick或缩放步长。救援现金是被测命令之前的合法计算输入，费用、资格、人数和救援规则不改。三个创建端均使用当前生产接口；没有写入已聘用、移动完成或工资已结算结果。

所有恢复只携完整facts，不复制运行时缓存。时间、价格和账目断言绑定本次真实命令及现行报价；本专项不声称完成医院全流程、SQLite写盘或性能验证。共享临床/操作/房间/空间staff前提使用HospitalFactory._add_staff，从各自真实创建边界记录world.sim_tick，不在游戏中回填历史。
