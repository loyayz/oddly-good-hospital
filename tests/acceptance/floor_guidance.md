# 楼层导诊与诊室邻近候诊专项

依据：医院日常§6.1、入口仅一楼、每个新目的地先导诊再实际到达入队。原临床服务收费、资格和安全边界不变。

本组可单例执行：

```
godot --headless --path . --script res://tests/acceptance/floor_guidance_runner.gd -- /absolute/results.json --case=GUIDE-CROSS-FLOOR
```

不指定 `--case` 才执行本专题全部用例；不得把选择结果表述为全量验收。

- GUIDE-REAL-ARRIVAL：双方真实到台、完整6秒工作、真实目的地到达之前没有临床预约或当地序号。
- GUIDE-JSON：工作途中真实JSON编解码，新WorldState实例恢复相同状态并真实续完。
- GUIDE-CROSS-FLOOR：真实乘梯，进入目标层前不算到层，初始层与目标层各完成一次导诊；乘梯中JSON恢复。
- GUIDE-SAME-FLOOR-NEW-STAGE：连续GP工作不插入导诊；完成后新检查待办即使同设备也真实再导诊。
- GUIDE-NURSE-RECOVERY：缺当班护士不绕过导诊，恢复后继续。
- GUIDE-EXIT-BYPASS：导诊缺项期间仍能正常转诊、真实离院。
- GUIDE-ARRIVAL-ORDER：同时出发者按实际到台与目的地到达顺序，而非远端旧票预占位置。
- GUIDE-DESK-BUILD-RECOVERY：缺台后通过实际建造命令补齐，患者自动恢复。
- GUIDE-NURSE-SAFE-HANDOFF：导诊中换班先安全完成，原护士实际离位，另一护士接任。
- GUIDE-LOCAL-SEATS：真实坐到诊室附近椅子，远处/上楼手动选座失败且原状态不变，房内近点不算公共候诊。
- GUIDE-DESK-REMOVAL：护士实际到台后合法拆除空闲导诊台，原岗位解除，不瞬移、不残留工作锁。
- GUIDE-MOVE-OWNERSHIP：相同目标由其他任务接管时清除导诊行程标签，之后离岗不能取消外部任务。

本组的具名初态是合法已登记临床待办，不用伪造在途完成、导诊收据或目的地到达替代被测过程。另有独立完整HospitalSimulation从入院至出院、真实排班、双桌、缺项恢复与三格双方服务证据，和本组分开记录。

- GUIDE-SAVE-GUARDS：真实已到达及离岗状态为输入；当前原房间身份完整保存和绑定，缺失或非字符串身份被只读拒绝，绑定不补造；损坏的导诊复查字段和离岗坐标同样被拒绝。

配置/入口计算边界在guidance_content_entry.gd；新样板经济由CORE-02调用starter_economy.gd，按真实账本、员工及维护对象推导，不用旧固定人数。约10.0014日是期望预算参考，不是随机维修或未来经营保证。


## 导诊职责归台专项

单独入口只执行所选台域用例，不包含原13例或护士所有权8例：

```sh
godot --headless --path . --script res://tests/acceptance/guidance_desk_ownership_runner.gd -- /absolute/results.json --case=GUIDE-LIFE-CHANGE-DESK
```

- GUIDE-LIFE-CHANGE-DESK：真实到旧台排号、真实饮水期间正式拆旧建新，返回者不能携旧台队号/站位超越已到新台的人；新台到场之前没有新号。
- GUIDE-LIFE-CLOSED-DESK：正式准备改建关闭旧台而非拆除，其余真实换台资格要求相同。
- GUIDE-LIFE-CHANGE-DESK-JSON：生活返回换台途中真实JSON编解码并创建新WorldState，继续真实返回及新台排队。
- GUIDE-DESK-SAVE-OWNERSHIP：真实已开工台服务的护士、患者票、请求标识、同台唯一服务、预约患者/职员、队序归台七类错配快照均只读拒绝；缺失当前队序归台身份只读拒绝；当前格式的新实例恢复保留本台工时。
- GUIDE-DESK-STAFF-PAUSE：首位患者开工、后续患者实际入队后安排原护士休息。原服务完成，后续患者保留同台队序，替班实际到岗前无导诊工时。缺员状态可保存恢复，替班到场后完成60tick。
- GUIDE-DESK-CLOSE-ACTIVE：实际开工剩30tick时正式准备改建关台，原位安全完成余30tick且不接新患者；正式取消改建重新开放后新服务真实进行。

用例从合法边界开始，所有被测到场、饮水、离位和工作均真实推进，不通过设置移动完成、瞬移或改变模拟步长跳过过程。原完整模拟与相关临床/护士专项按实际影响另选，不因新增文档默认全量重跑。


## 同一导诊台搬移后的现场排队参与

```sh
godot --headless --path . --script res://tests/acceptance/guidance_desk_participation_runner.gd -- /absolute/results.json
```

- GUIDE-DESK-INVENTORY-MOVE：正常暂停UI命令面 `HospitalSimulation.apply` 先库存再以 inventory_id 放回远位置，同物件ID、两命令间无dispatch；近新址者实际先到先服务，尚在走回的旧号不远程阻挡。
- GUIDE-DESK-DIRECT-MOVE：正式 build_move 同样暂停本地参与，人物须真实走回，不改原票及同台号码。
- GUIDE-DESK-INVENTORY-SAME-PLACE：正常库存后原位置放回，旧号仍真实在当前队点时保持原优先序，不因两次建造命令重新排号。
- GUIDE-DESK-LIFE-LOCAL-PAUSE：实际饮水期间不挡本台已到场者，返回原台后恢复旧票及号码，双方真实工作、各完成一次。
- GUIDE-DESK-PRIORITY-LIVE-STATE：合法‘新患者已在新台排队点’输入先调用prepare，旧号尚未更新旧phase/旧目标且无move时也不阻挡；不能依赖遍历顺序或等待旧号先改phase。后续到台工作与旧号返回仍真实推进。

这里只区分历史号码与当前实际参与，不改全局临床票顺序、不取消已开始服务，不建立性能缓存。

## 不可达目的地与重新选择

`guidance_target_reselection_runner.gd` 的10项用例覆盖：真实导诊后电梯故障，正常建造可达替代诊室并重新实际导诊/到达；没有替代时保持安全等待、JSON恢复后真实乘梯继续；正常准备改建关闭或拆除旧目标后的重选；没有任何诊室时不重复服务，正常新建后继续；临时身体占据不能被当成目标永久不可达。故障覆盖跨层移动请求之前和已有真实移动之后，并检查已有移动受临时身体阻挡后继续到达。另覆盖已选楼上排队点被临时占据且电梯失效的组合：即使原占位者始终不动，也能重新导诊并实际到达楼下可达诊室。

目的地重选只在既有观察周期或导诊/目的地接近失败处，检查忽略临时人群的实际路线。存在可达替代时保留就诊票与等待历史，清理本人的旧台/移动并重新导诊；没有替代时保留待办，不反复完成无效导诊，不远程加入新队列、不提前占医生/诊室。


## 诊室附近的座椅腾空

`clinic_seat_vacancy_runner.gd` 支持 `--case=GUIDE-SEAT-VACANCY`。三位门诊患者完成导诊并实际到达诊室附近。第一位患者真实入座后，另外两位站定等待。第一位被临床叫号后走向诊室内的服务位，身体离开座椅占用范围后才触发抽签。

核对抽签只选一人走向椅子，患者实际到场后才取得占用。另一位在原地等待，临床票号继续有效。`GUIDE-LOCAL-SEATS` 覆盖同层可用空椅、远椅和楼上座椅边界。
