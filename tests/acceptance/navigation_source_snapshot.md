# 导航完整来源快照专项

范围为RouteClearance完整来源值、NavigationCache封存所有权及来源变化后的当前通行计算。用例不包含计时，不注册PERF编号，不作为160人或完整游戏性能验收。

`navigation_source_full_capture_control.gd` 从当前事实独立复制完整导航来源。门口只投影身份、坐标、跨度、轴向及房间归属。来源比较核对字段、存储形式和整体判等归并。身体、墙门和预约权限依当前规则及独立几何条件验证。

## 独立选择

入口为`navigation_source_snapshot_runner.gd`。首参数是绝对结果路径，其余为下表选择器，可带`--case=`前缀。没有选择器时只执行本专项13项，未知项直接失败。

| 选择器 | 输入与操作 | 预期 |
| --- | --- | --- |
| SOURCE-PUBLIC | 捕获含实际预约的导航来源，修改返回快照后再修改真实障碍 | 完整字段和值与独立复制精确相同。快照容器独占可改，世界事实与已返回快照各自持有数据 |
| SOURCE-HOT | 同一World真实cache-owned entry；显式失效但来源完全相同；相同facts经setter；完整DTO恢复为新World | 热完整判等后借同一封存root/static root；metadata及graphs可变；新World自行建立独立cache，不复制旧服务cache；世界数组保持可改 |
| SOURCE-NESTED-BLOCKED | 既有blocked坐标数组原地修改，调用已有invalidate | 原source不追改，当前全值与独立capture一致；实际reason和路径与冷计算一致 |
| SOURCE-NESTED-PLOTS | 合法历史产权输入的第二地块原地从[2,2]改为[2,1]，同步完成高度索引 | 保留原point容器与集合数量；完整来源和当前产权通行更新 |
| SOURCE-NESTED-WALLS | 当前命令产生合法删旧墙/建新墙投影；完整facts在原容器内更新 | floor.wall_edges变化被读取，原快照不变，原整份静态身份失效 |
| SOURCE-NESTED-DOOR | 当前普通移动门命令产生合法同墙门位投影 | door.cell嵌套变化进入全来源，当前墙门reason和路径与冷计算一致 |
| SOURCE-NESTED-ROOM | 当前旋转及移动空房间命令产生合法投影 | origin/size/cells/wall_edges原嵌套容器保留且值更新；原source独占，新静态身份正确 |
| SOURCE-NESTED-FACILITY | 当前普通设施移动命令产生合法投影 | cell实际变化进入source，集合数量与原根保持，原快照不被追改 |
| SOURCE-NESTED-CONNECTOR | 安全拆除未使用电梯并建造旋转电梯。在计算世界发布连接器身份变更，保留对应数组容器 | 当前来源读取新身份及完整几何。连接器数量相同，新坐标和足迹与独立复制一致 |
| SOURCE-REPLACEMENT | 相同数量房间/设施容器替换，完整facts setter改变合法障碍 | 不以数量或引用代替完整来源读取；原source保持，当前完整来源/身份及通行计算更新 |
| SOURCE-NUMBERS | 仅将_grid_point允许的整值设施坐标改为等值float；再同时改变真实障碍 | 以原整体Dictionary==结果决定root是否复用；不同分支保留本次整个新payload中的float存储形式，不局部借回旧坐标 |
| SOURCE-OCCUPANCY | 正式reserve/grant/revoke/release；另一个合法体型以实际报价取得不同使用区域 | 仅权限/区域改变沿原same_static归并保留旧静态owner；完整占用身份变化；无权限点阻挡、所有者/授权者点可通，撤权后再阻挡；安全释放由原接口执行 |
| SOURCE-BED | 2×3 格护理床使用合法体型的实际报价与预留 | 展开后的 3×3 格足迹进入静态来源，静态身份失效。导航完整来源独占，世界事实保持可编辑 |

## 前提与规则交接

普通房间、M37、电梯、空病房和EQ05组成合法计算夹具。完成楼板沿现有SPACE前提表示。每个用例从合法输入建立独立世界，复制完整事实和随机流。几何变化后由World.validate核对。病床用例使用窄床内容在合法病房中建立独立前提。

墙、门、房间、设施、连接器的变体在独立World中通过当前操作生成完整合法结果；只将结果facts移到计算World，保持对应原Array/Dictionary容器以检验原地变更的依赖。不修改操作价格、资格、数量或失败条件，不用布局直接修改证明任何移动已经完成。连接器只测试当前支持的安全拆除和新建，不添加旋转/移动旧连接器的命令。

区域与病床变体从合法物种体型中选择原facility_geometry_quote确实接受的完整报价。若没有合法不同区域或实际展开输入，该项明确前提失败；不手工扩大预约、不写假占用、不强制移动或完成交通。普通设施预约是尚未开始服务的计算边界，原拥有者身体已经在区域外，release_adaptations仍执行原实际安全判断。

SourceObserver只观察实际NavigationCache的_store_source/_freeze_source_payload入口，首次查询由生产代码创建同World resident entry。它检查两个发布payload都不含任何当前facts容器别名，并递归检查封存树和世界可变性。临时投影不得被当成可持久封存payload；entry metadata和graph proof容器不在封存范围。所有cache归属关系都取自实际条目，不手工制造或向新World安装运行时缓存。

每次变化后同时检查：独立原完整来源值、原整体==与same_static归并、static/full身份、旧payload不追改、发布/封存无facts别名；当前reason在产权、障碍、设施、连接器等代表点与独立完整来源冷计算相同。自由走廊[40,90]到[42,90]还独立要求合法且距离2，完整返回路径与冷计算一致。查询前后完整facts精确相同，涵盖资金、实体ID、随机流及其余事实。

## 既有覆盖的最小选择

首选复用`navigation_static_versions.gd.run()`覆盖现有来源/static区分、真实预约权限、病床展开、投影和恢复；复用`reference_route_permissions.gd.run_case(sim,content)`一次，该入口已经调用`navigation_static_reuse.run_case`，不再重复调用后者。它们分别由SPACE-55与SPACE-51组织，但仅此两文件来源获取优化不需要无条件跑这两个大用例包含的全部无关成员/交通专项；可在正式功能入口中选择已有helper边界。

需要扩大范围的触发条件是完整来源消费者结果发生差异或身份/权限测试失败，而不是提交号变化。设施类型桶和区域索引未修改，PERF-16成员规则仅复用相关实现与内容未变化的既有证据。独立新增用例仍需真实执行，静态源码存在不等于通过。
