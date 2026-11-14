# 环境 worker seed 的只读归属

依据为 `docs/design/08-hospital-life.md` §1、§2 的地点观察与最近候诊环境分，以及 §4 的环境覆盖规则。

本批工作任务共享所需楼层的当前覆盖表和历史覆盖表。各楼层的借用描述只读。主线程在任务结束并释放借用后恢复写入。工作线程写入各自的临时缓存，缺失查询继续执行原生完整求解。

`environment_seed_full_reference.gd` 独立复制所有楼层的两张表，沿同一采样流程对照完整结果。测试子类委托生产批次判断空来源，保持完整请求和任务协议。

用例可独立执行。

- `ENV-SEED-FLOORS` 覆盖两个有工作任务的楼层、一个空来源观察楼层和一个无本批观察的楼层。两个半径、两类边、重复原点和原生冷查询共完成五个观察和四个任务，核对事实、缓存值及发现顺序。
- `ENV-SEED-PRIORITY` 检查私有覆盖优先、当前查询优先于历史、显式空值触发求解、空字典作为有效命中，以及楼层重建使历史失效。
- `ENV-SEED-FRESH` 在人物位置、布局、事实归属、世界及内容实例变化后完整采样，逐边界核对事实、任务和借用释放。
- `ENV-SEED-OWNERSHIP` 检查两次分数坐标查询共用一个楼层描述、源表引用一致、命中免除求解，并用独立冷查询核对原生结果和插入顺序。

运行以下命令可选定用例。

```sh
godot --headless --path . --script res://tests/acceptance/environment_seed_filter_runner.gd -- <result.json> ENV-SEED-FLOORS ENV-SEED-PRIORITY ENV-SEED-FRESH ENV-SEED-OWNERSHIP
```

`GROW-75` 同时核对当前与历史优先级、空字典命中、只读描述、楼层重建和借用释放。

局部专项验证缓存归属和业务结果，不替代固定负载性能验收。
