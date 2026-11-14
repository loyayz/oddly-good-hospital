# 当前导诊格式专项

```text
--script res://tests/acceptance/guidance_current_schema_runner.gd -- <绝对结果路径.json>
```

新医院首次初始化完整创建导诊模块，重复绑定不改变事实。已存在模块必须保存 releases、clinic_queues 和每条就诊的原房间身份；缺字段或错误集合类型只读拒绝，绑定不迁移或补造。

尚未实际排号的 seek 和合法 reset 状态可以没有 queue_seq、queue_desk_id。已排号的记录必须声明属于当前台的 queue_desk_id。真实开工后的所有权、原工时、当前格式 JSON 恢复及一次完成由 GUIDE-DESK-SAVE-OWNERSHIP 检查；真实到达后的原房间与离岗字段由 GUIDE-SAVE-GUARDS 检查。

初始化和 seek/reset 用例是操作边界计算，不声称已经完成行走、入队或服务。
